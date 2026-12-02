# Input and peripheral daemons for desktops: OOM killer, keyd and logid.
{ config, ... }:
{
  flake.modules.nixos.peripherals.imports = with config.flake.modules.nixos; [
    earlyoom
    keyd
    logid
  ];
}
