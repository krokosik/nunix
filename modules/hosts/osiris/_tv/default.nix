inputs: {
  imports = [
    (import ./apps.nix inputs)
    ./audio.nix
    ./nm-stub.nix
    inputs.self.modules.nixos.bluetooth-system
    inputs.self.modules.nixos.kdeconnect
    (import ./theme.nix inputs)
    ./power.nix
    (import ./session.nix inputs)
    ./user.nix
  ];
}
