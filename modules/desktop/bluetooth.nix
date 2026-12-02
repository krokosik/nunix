# Bluetooth: the system stack and Blueman, the shared autoconnect plugin for every
# user, and the primary user's device list (homeManager.bluetooth-private).
{ config, ... }:
{
  # System stack only, for hosts without Home Manager desktops (osiris TV).
  flake.modules.nixos.bluetooth-system = {
    hardware.bluetooth = {
      enable = true;
      powerOnBoot = true;
    };

    services.blueman.enable = true;
  };

  flake.modules.nixos.bluetooth = {
    imports = [ config.flake.modules.nixos.bluetooth-system ];
    home-manager.sharedModules = [ config.flake.modules.homeManager.bluetooth ];
  };

  flake.modules.homeManager.bluetooth =
    { lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      dconf.settings."org/blueman/general".plugin-list = singleton "AutoConnect";
    };

  flake.modules.homeManager.bluetooth-private =
    { lib, ... }:
    let
      inherit (lib.hm) gvariant;
      inherit (lib.lists) singleton;
      inherit (gvariant) mkTuple;
    in
    {
      # Blueman uses the zero UUID for device connections; audio UUIDs are unsupported.
      dconf.settings."org/blueman/plugins/autoconnect".services = singleton (mkTuple [
        "04:52:C7:C7:B4:63" # QC35
        "00000000-0000-0000-0000-000000000000"
      ]);
    };
}
