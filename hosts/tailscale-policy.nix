{ lib, ... }:
let
  inherit (lib.lists) singleton;
in
{
  nunix.tailscalePolicy = {
    homelabServer = "osiris";
    vps = "anubis";
    workstation = "lindbladian";
    phone = "khonsu";
    funnelHosts = singleton "isis";
  };
}
