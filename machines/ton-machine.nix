{ pkgs, ... }:
{
  imports = [
    ./ton-machine
    ../pkgs/dev.nix
  ];

  environment.systemPackages = [
    pkgs.unstable.opencode
    pkgs.unstable.opencode-desktop
    (pkgs.callPackage ../pkgs/codex-desktop.nix { })
  ];
}
