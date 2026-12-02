{ inputs, ... }:
{
  imports = [
    ./apps.nix
    ./audio.nix
    ./nm-stub.nix
    inputs.self.modules.nixos.bluetooth-system
    inputs.self.modules.nixos.kdeconnect
    ./theme.nix
    ./power.nix
    ./session.nix
    ./user.nix
  ];
}
