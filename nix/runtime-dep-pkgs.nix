{ lib, pkgs, nvidiaPackage }:
(with pkgs; [
  which
  gawk
  procps
  python3
  util-linux
  polkit
  cryptsetup
]) ++ lib.optional (nvidiaPackage != null) nvidiaPackage
