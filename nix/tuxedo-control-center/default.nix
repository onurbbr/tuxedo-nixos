{
  pkgs,
  lib,
  stdenv,
  fetchurl,
  rpm,
  cpio,
  asar,
  nodejs_24,
  electron_45,
  python3,
  udev,
  makeWrapper,
  autoPatchelfHook,
  nvidiaPackage ? null,
}:

let
  ## Update Instructions
  #
  # see ./README.md
  version = "3.1.4";

  nodejs = nodejs_24;

  runtime-dep-path = lib.makeBinPath (
    (import ../runtime-dep-pkgs.nix) { inherit pkgs lib nvidiaPackage; }
  );

  # Upstream's compiled single-instance guard treats a missing SingletonLock
  # (or one whose PID is dead) as "another instance is running" and exits.
  # Electron's own requestSingleInstanceLock (applicationLock) already tells
  # us whether we are the only instance, so only exit when the PID from the
  # lock file is actually alive.
  singletonOld = lib.removePrefix "SENTINEL\n" ''
    SENTINEL
            if (singletonLock) {
                const singletonLockId = Number.parseInt(singletonLock.match(/(?<=-)(?!.*-).*/)[0], 10);
                if (singletonLockId !== process.pid) {
                    console.log(`initMain: SingletonLock check failed ("''${singletonLockId}" !== "''${process.pid}")`);
                    electron_1.app.exit(0);
                }
            }
            else {
                console.log('initMain: SingletonLock check failed');
                electron_1.app.exit(0);
            }
  '';

  singletonNew = lib.removePrefix "SENTINEL\n" ''
    SENTINEL
            if (singletonLock) {
                const singletonLockId = Number.parseInt(singletonLock.match(/(?<=-)(?!.*-).*/)[0], 10);
                if (singletonLockId !== process.pid) {
                    let otherInstanceAlive = false;
                    try {
                        process.kill(singletonLockId, 0);
                        otherInstanceAlive = true;
                    }
                    catch (err) {
                        otherInstanceAlive = false;
                    }

                    if (otherInstanceAlive) {
                        console.log(`initMain: SingletonLock check failed ("''${singletonLockId}" !== "''${process.pid}")`);
                        electron_1.app.exit(0);
                    }
                }
            }
  '';
in
stdenv.mkDerivation {
  pname = "tuxedo-control-center";
  inherit version;

  # Official prebuilt RPM. We repackage it instead of building from source so
  # that the app and service match the binaries TUXEDO actually ships.
  src = fetchurl {
    url = "https://rpm.tuxedocomputers.com/fedora/45/x86_64/base/tuxedo-control-center_${version}.rpm";
    hash = "sha256-lWMbQguXvdqAuLMFwH4MBAJBJ9AEeLiljfX/AK+iXhA=";
  };

  nativeBuildInputs = [
    rpm
    cpio
    asar
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    udev
    stdenv.cc.cc.lib
  ];

  unpackPhase = ''
    runHook preUnpack
    ${rpm}/bin/rpm2cpio "$src" | ${cpio}/bin/cpio -idm --no-absolute-filenames --no-preserve-owner
    runHook postUnpack
  '';

  dontBuild = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    appDir=$out/share/tuxedo-control-center

    # The Electron app ships as an asar archive. Extract it so we can patch
    # the hardcoded paths below; Electron runs the resulting directory just
    # like it would run the archive.
    asar extract opt/tuxedo-control-center/resources/app.asar "$appDir"
    cp -R opt/tuxedo-control-center/resources/app.asar.unpacked/. "$appDir/"

    # usocket's `bindings` helper resolves native modules from the nearest
    # package.json (the app root), not from node_modules.
    mkdir -p "$appDir/build/Release"
    cp opt/tuxedo-control-center/resources/app.asar.unpacked/node_modules/usocket/build/Release/uwrap.node \
       "$appDir/build/Release/uwrap.node"

    # TCC hardcodes /opt/tuxedo-control-center paths for its daemon and
    # camera helpers, and /etc/tcc for its state. Replace them with store
    # paths so the package works on NixOS.
    while IFS= read -r file; do
      substituteInPlace "$file" \
        --replace-quiet "/opt/tuxedo-control-center/resources/dist/tuxedo-control-center/data/service/tccd" "$out/bin/tccd" \
        --replace-quiet "/opt/tuxedo-control-center/resources/dist/tuxedo-control-center/data/camera/cameractrls.py" "$out/cameractrls/cameractrls.py" \
        --replace-quiet "/opt/tuxedo-control-center/resources/dist/tuxedo-control-center/data/camera/v4l2_kernel_names.json" "$out/cameractrls/v4l2_kernel_names.json" \
        --replace-quiet "/etc/tcc" "/var/lib/tcc"
    done < <(grep -rl --include='*.js' -e '/opt/tuxedo-control-center' -e '/etc/tcc' "$appDir")

    if grep -rq --include='*.js' -e '/opt/tuxedo-control-center' -e '/etc/tcc' "$appDir"; then
      echo "error: TCC still contains unpatched /opt or /etc/tcc paths" >&2
      exit 1
    fi

    substituteInPlace "$appDir/dist/tuxedo-control-center/e-app/e-app/backendAPIs/initMain.js" \
      --replace-fail ${lib.escapeShellArg singletonOld} ${lib.escapeShellArg singletonNew}

    # Upstream writes this helper to /usr/libexec, which is read-only on
    # NixOS. Keep it in TCC's state directory instead.
    substituteInPlace "$appDir/dist/tuxedo-control-center/e-app/e-app/backendAPIs/systemInfosAPI.js" \
      --replace-fail "const systemInfosTmpFilePath = '/usr/libexec/tuxedo-control-center/systeminfos.sh';" \
                     "const systemInfosTmpFilePath = '/var/lib/tcc/systeminfos.sh';"

    # Upstream hardcodes the Debian/Arch location of cryptsetup.
    substituteInPlace "$appDir/dist/tuxedo-control-center/e-app/e-app/backendAPIs/cryptAPI.js" \
      --replace-fail "/usr/sbin/cryptsetup" "${pkgs.cryptsetup}/bin/cryptsetup"

    # Camera helper invoked by the GUI and the udev rule.
    mkdir -p "$out/cameractrls"
    cp opt/tuxedo-control-center/resources/dist/tuxedo-control-center/data/camera/cameractrls.py "$out/cameractrls/"
    cp opt/tuxedo-control-center/resources/dist/tuxedo-control-center/data/camera/v4l2_kernel_names.json "$out/cameractrls/"
    substituteInPlace "$out/cameractrls/cameractrls.py" \
      --replace-fail '#!/usr/bin/env python3' '#!${python3}/bin/python3'
    chmod +x "$out/cameractrls/cameractrls.py"

    # Upstream 3.1.4 only generates the application desktop entry during
    # deb/rpm packaging, so install our own instead of relying on the RPM's
    # generated copy.
    install -Dm644 ${./com.tuxedocomputers.tcc.desktop} \
      "$out/share/applications/com.tuxedocomputers.tcc.desktop"
    substituteInPlace "$out/share/applications/com.tuxedocomputers.tcc.desktop" \
      --replace-fail "@out@" "$out"

    # Tray autostart entry.
    install -Dm644 etc/xdg/autostart/tuxedo-control-center-tray.desktop \
      "$out/etc/xdg/autostart/tuxedo-control-center-tray.desktop"
    substituteInPlace "$out/etc/xdg/autostart/tuxedo-control-center-tray.desktop" \
      --replace-fail "Exec=/opt/tuxedo-control-center/tuxedo-control-center --tray" \
                     "Exec=$out/bin/tuxedo-control-center --tray"

    install -Dm644 usr/share/icons/hicolor/scalable/apps/tuxedo-control-center.svg \
      "$out/share/icons/hicolor/scalable/apps/tuxedo-control-center.svg"
    install -Dm644 usr/share/metainfo/com.tuxedocomputers.tcc-gui.metainfo.xml \
      "$out/share/metainfo/com.tuxedocomputers.tcc-gui.metainfo.xml"
    substituteInPlace "$out/share/metainfo/com.tuxedocomputers.tcc-gui.metainfo.xml" \
      --replace-fail '<launchable type="desktop-id">tuxedo-control-center.desktop</launchable>' \
                     '<launchable type="desktop-id">com.tuxedocomputers.tcc.desktop</launchable>'

    # Polkit policy for the pkexec fallback used by the GUI.
    install -Dm644 usr/share/polkit-1/actions/com.tuxedocomputers.tccd-service.policy \
      "$out/share/polkit-1/actions/com.tuxedocomputers.tccd-service.policy"
    substituteInPlace "$out/share/polkit-1/actions/com.tuxedocomputers.tccd-service.policy" \
      --replace-fail "/opt/tuxedo-control-center/resources/dist/tuxedo-control-center/data/service/tccd" \
                     "$out/bin/tccd"

    # D-Bus policy. NixOS' services.dbus.packages picks this up.
    install -Dm644 usr/share/dbus-1/system.d/com.tuxedocomputers.tccd-dbus.conf \
      "$out/etc/dbus-1/system.d/com.tuxedocomputers.tccd-dbus.conf"

    # udev rule for the webcam helper. NixOS' services.udev.packages picks
    # this up.
    install -Dm644 usr/lib/udev/rules.d/99-webcam.rules \
      "$out/lib/udev/rules.d/99-webcam.rules"
    substituteInPlace "$out/lib/udev/rules.d/99-webcam.rules" \
      --replace-fail "/usr/bin/python3" "${python3}/bin/python3" \
      --replace-fail "/opt/tuxedo-control-center/resources/dist/tuxedo-control-center/data/camera/cameractrls.py" \
                     "$out/cameractrls/cameractrls.py" \
      --replace-fail "/opt/tuxedo-control-center/resources/dist/tuxedo-control-center/data/camera/v4l2_kernel_names.json" \
                     "$out/cameractrls/v4l2_kernel_names.json" \
      --replace-fail "/etc/tcc/webcam" "/var/lib/tcc/webcam"

    # The service daemon (tccd) is a plain Node script bundled with esbuild
    # upstream. Run it on the nix-provided Node instead of the pkg binary
    # shipped in the RPM.
    makeWrapper ${nodejs}/bin/node "$out/bin/tccd" \
      --add-flags "$appDir/dist/tuxedo-control-center/service-app/service-app/esbuild.js" \
      --prefix NODE_PATH : "$appDir/node_modules" \
      --prefix PATH : "${runtime-dep-path}"

    # The GUI runs on the nix-provided Electron. Pin Electron 45 for now;
    # the app package.json is at the app root, so Electron detects the
    # correct version and packaged mode without extra flags.
    makeWrapper ${electron_45}/bin/electron "$out/bin/tuxedo-control-center" \
      --add-flags "--class=com.tuxedocomputers.tcc" \
      --add-flags "$appDir" \
      --prefix NODE_PATH : "$appDir/node_modules" \
      --prefix PATH : "${runtime-dep-path}"

    runHook postInstall
  '';

  meta = with lib; {
    description = "Fan and power management GUI for Tuxedo laptops";
    homepage = "https://github.com/tuxedocomputers/tuxedo-control-center/";
    license = licenses.gpl3Plus;
    maintainers = [ "onurbbr" ];
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
  };
}
