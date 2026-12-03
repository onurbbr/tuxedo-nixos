# How to update

1. Run `update.sh` with the target version, e.g. `./update.sh 3.1.4`.
   It prints the new `version` and `src.hash`.
1. Update those two values in [default.nix](./default.nix).
1. Check whether the upstream toolchain changed (Node version in
   `package.json`). If so, bump `nodejs_*` in
   [default.nix](./default.nix) and the corresponding inputs in
   [flake.nix](../../flake.nix) accordingly. The GUI is currently pinned
   to nixpkgs' `electron_45` attribute. Bump it deliberately after testing
   the app against the newer Electron major.
1. Check `MOD_API_MIN_VERSION` in
   `src/native-lib/tuxedo_io_lib/tuxedo_io_ioctl.h` upstream against the
   `tuxedo-drivers` version assertion in [module.nix](../module.nix).
1. Build and test:
   - `nix build .#default`
   - `./result/bin/tccd --version`
   - `./result/bin/tuxedo-control-center`

## Packaging notes

This package repackages the official prebuilt RPM instead of building
TCC from source. This keeps the shipped Electron app and service bundle
in sync with what TUXEDO actually distributes.

- The RPM is unpacked with `rpm2cpio`, and the Electron app is extracted
  from `resources/app.asar` so its hardcoded paths can be patched.
- The app runs on nixpkgs' `electron_45`; the bundled Electron binary from
  the RPM is not installed. The pin avoids depending on an EOL Electron
  while keeping the runtime on a tested major version.
- The service daemon is the esbuild bundle from the RPM, run on the
  nix-provided Node instead of the bundled `@yao-pkg/pkg` binary.
- The application desktop entry is installed by the derivation itself,
  because upstream 3.1.4 only generates it during deb/rpm packaging. The
  metainfo launchable ID is adjusted to the installed desktop file.
- Hardcoded `/opt/tuxedo-control-center/...` paths are replaced with
  store paths, and `/etc/tcc` is moved to `/var/lib/tcc` (created by
  `systemd.tmpfiles.rules` in the NixOS module).
- The upstream single-instance guard is patched to tolerate a missing or
  stale Chromium `SingletonLock`.
- The systemd units are defined by the NixOS module, not taken from the
  RPM. The module also installs the udev rule, D-Bus policy, polkit
  action, desktop entry, and tray autostart entry.
