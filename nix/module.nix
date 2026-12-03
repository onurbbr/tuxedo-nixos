{ config, lib, pkgs, tuxedo-control-center, ... }:

with lib;

let
  cfg = config.hardware.tuxedo-control-center;
  tuxedo-drivers = config.boot.kernelPackages.tuxedo-drivers;
  tuxedoPkg = if lib.elem "nvidia" config.services.xserver.videoDrivers then
    tuxedo-control-center.override {
      nvidiaPackage = config.hardware.nvidia.package.bin;
    }
  else
    tuxedo-control-center;
  runtime-deps = ((import ./runtime-dep-pkgs.nix) {
    inherit lib pkgs;
    nvidiaPackage =
      if lib.elem "nvidia" config.services.xserver.videoDrivers then
        config.hardware.nvidia.package.bin
      else
        null;
  });
in {
  options.hardware.tuxedo-control-center = {
    enable = mkEnableOption ''
      Tuxedo Control Center, the official fan and power management UI
      for Tuxedo laptops.

      This module does not offer any hardcoded configuration. So you
      will get the default configuration until you change it in the
      Tuxedo Control Center.
    '';

    package = mkOption {
      type = types.package;
      default = tuxedoPkg;
      defaultText = "pkgs.tuxedo-control-center";
      description = ''
        Which package to use for tuxedo-control-center.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = !config.hardware.tuxedo-rs.enable;
        message = "Tuxedo Control Center is incompatible tuxedo-rs";
      }
      {
        assertion = !config.hardware.tuxedo-rs.tailor-gui.enable;
        message = "Tuxedo Control Center is incompatible with tailor";
      }
    ];
    hardware.tuxedo-drivers.enable = true;
    boot.kernelModules = [
      # Tuxedo Control Center has a requirement on the minimum version
      # of "tuxedo_io" kernel module.
      # The exact requirement is currently in the
      # "src/native-lib/tuxedo_io_lib/tuxedo_io_ioctl.h" file of tuxedo-control-center
      # (i.e. the #define of MOD_API_MIN_VERSION).
      # The respective version of the module itself is in the
      # "src/tuxedo_io/tuxedo_io.c" file of tuxedo-drivers
      # (i.e. the #define of MODULE_VERSION).
      (warnIf ((builtins.compareVersions tuxedo-drivers.version "4.12.1") < 0)
        "Tuxedo Control Center requires at least version 4.12.1 of tuxedo-drivers; current version is ${tuxedo-drivers.version}"
        "tuxedo_io")
    ];

    environment.systemPackages = [ cfg.package ];
    services.dbus.packages = [ cfg.package ];
    services.udev.packages = [ cfg.package ];

    # The GUI needs pkexec for the actions that write TCC's state through
    # tccd (and for a few optional system actions).
    security.polkit.enable = mkDefault true;

    # TCC keeps its settings and logs outside of /etc, because /etc is
    # read-only on NixOS.
    systemd.tmpfiles.rules = [
      "d /var/lib/tcc 0755 root root -"
      "d /var/log/tccd 0755 root root -"
    ];

    # The RPM ships a tray autostart entry. Install it system-wide so that
    # the tray instance starts with the user's desktop session.
    environment.etc."xdg/autostart/tuxedo-control-center-tray.desktop".source =
      "${cfg.package}/etc/xdg/autostart/tuxedo-control-center-tray.desktop";

    systemd.services.tccd = {
      path = [ cfg.package ];

      description = "Tuxedo Control Center Service";

      wantedBy = [ "multi-user.target" ];
      after = [ "dbus.service" ];

      serviceConfig = {
        Type = "simple";
        ExecStart = "${cfg.package}/bin/tccd --start";
        ExecStop = "${cfg.package}/bin/tccd --stop";
        Restart = "always";
        RestartSec = 3;
      };
    };

    systemd.services.tccd-sleep = {
      path = [ cfg.package ];

      description = "Tuxedo Control Center Service (sleep/resume)";

      wantedBy = [ "sleep.target" ];

      unitConfig = {
        StopWhenUnneeded = "yes";
        Before = [ "sleep.target" ];
      };

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = "yes";

        ExecStart = "${config.systemd.package}/bin/systemctl stop tccd";
        ExecStop = "${config.systemd.package}/bin/systemctl start tccd";
      };
    };
  };
}
