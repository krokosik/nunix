{ inputs, ... }:
{
  imports = [
    ./apps.nix
    ./audio.nix
    ./nm-stub.nix
    inputs.self.modules.nixos.bluetooth-system
    ../../../modules/desktop/kdeconnect.nix
    ./theme.nix
    ./power.nix
    ./session.nix
    ./user.nix
  ];
}
