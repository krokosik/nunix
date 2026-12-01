# Fleet inventory: flake-level data (each host sets its own entry in
# modules/hosts/<h>/default.nix), exposed read-only to every NixOS host.
{ config, lib, ... }:
let
  inherit (lib.options) mkOption;
  inherit (lib.types)
    attrsOf
    nullOr
    str
    submodule
    ;
  flakeConfig = config;
  hostType = submodule {
    options = {
      user = mkOption {
        type = str;
        default = "krokosik";
        description = "Primary user account on this device.";
      };
      tailscale = {
        ipv4 = mkOption {
          type = str;
          description = "Tailscale IPv4 address of this device.";
        };
        ipv6 = mkOption {
          type = str;
          description = "Tailscale IPv6 address of this device.";
        };
      };
      hostKey = mkOption {
        type = nullOr str;
        default = null;
        description = ''
          ED25519 public key of /etc/ssh/ssh_host_ed25519_key, also presented by
          Tailscale SSH. Set it only for devices accepting SSH: each one gets a
          pinned known_hosts entry and a generated ssh_config block.
        '';
      };
      userKey = mkOption {
        type = nullOr str;
        default = null;
        description = "Public key of the primary user's id_ed25519, registered as a read-only GitHub deploy key.";
      };
    };
  };
in
{
  options.nunix = {
    hosts = mkOption {
      type = attrsOf hostType;
      description = "Shared device inventory, identical on every host.";
    };
    tailnetDomain = mkOption {
      type = str;
      default = "chimp-qilin.ts.net";
      description = "Tailscale MagicDNS suffix.";
    };
    systemEmail = mkOption {
      type = str;
      default = "krokosik@pm.me";
      description = "Destination address for system email reports (e.g. root mail)";
    };
    publicDomain = mkOption {
      type = str;
      default = "krokosik.com";
      description = "Public domain name for the system, used for email and other services";
    };
  };

  # devices without a NixOS config
  config.nunix.hosts.xq-dq72.tailscale = {
    ipv4 = "100.65.12.86";
    ipv6 = "fd7a:115c:a1e0::5e3a:c56";
  };

  config.flake.modules.nixos.fleet =
    { config, ... }:
    {
      options = {
        nunix = {
          hosts = mkOption {
            type = attrsOf hostType;
            readOnly = true;
            default = flakeConfig.nunix.hosts;
            description = "Shared device inventory, identical on every host.";
          };
          self = mkOption {
            type = hostType;
            readOnly = true;
            default = config.nunix.hosts.${config.networking.hostName};
            description = "Inventory entry of the current host. Set values in nunix.hosts instead.";
          };
          tailnetDomain = mkOption {
            type = str;
            readOnly = true;
            default = flakeConfig.nunix.tailnetDomain;
            description = "Tailscale MagicDNS suffix.";
          };
        };
        systemEmail = mkOption {
          type = str;
          readOnly = true;
          default = flakeConfig.nunix.systemEmail;
          description = "Destination address for system email reports (e.g. root mail)";
        };
        publicDomain = mkOption {
          type = str;
          readOnly = true;
          default = flakeConfig.nunix.publicDomain;
          description = "Public domain name for the system, used for email and other services";
        };
        privateDomain = mkOption {
          type = str;
          readOnly = true;
          default = "ts.${config.publicDomain}";
          description = "Internal domain name, automatically derived from publicDomain";
        };
      };
    };
}
