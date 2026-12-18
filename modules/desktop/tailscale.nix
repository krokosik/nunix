{ config, ... }:
{
  flake.modules.nixos.desktop-tailscale =
    { lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = singleton config.flake.modules.nixos.tailscale;

      services.tailscale = {
        # Desktop nodes are authenticated interactively with `tailscale up`.
        # Deliberately leave authKeyFile unset so a reusable auth key is not
        # required in the desktop secrets.
        extraUpFlags = singleton "--advertise-tags=tag:desktop";
        extraSetFlags = singleton "--ssh";
      };
    };
}
