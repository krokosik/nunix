# The public ingress tunnel: a dedicated WireGuard link between the edge host,
# which receives public traffic, and the origin host that serves it. Hosts
# register in nunix.ingress.{edge,origin}; each gets the matching aspect and
# reads the other end's entry for its key and address.
{ config, lib, ... }:
let
  inherit (lib.attrsets)
    attrNames
    attrValues
    mapAttrs
    mapAttrsToList
    ;
  inherit (lib.lists) head length singleton;
  inherit (lib.modules) mkIf mkMerge;
  inherit (lib.options) mkOption;
  inherit (lib.strings) concatStrings;
  inherit (lib.types)
    attrsOf
    port
    raw
    str
    submodule
    ;

  inherit (config.flake.modules) nixos;
  inherit (config.nunix) hosts ingress;
  tunnel = ingress.tunnel;
  edgeName = head (attrNames ingress.edge);
  edge = ingress.edge.${edgeName};
  origin = head (attrValues ingress.origin);

  publicKey = mkOption {
    type = str;
    description = "Public key of this host's ingress WireGuard interface.";
  };

  # Interface, peer and secret common to both ends.
  endpointModule =
    { peer, address }:
    { config, ... }:
    {
      assertions = [
        {
          assertion = config.networking.useNetworkd;
          message = "Ingress WireGuard requires systemd-networkd.";
        }
        {
          assertion = length (attrNames ingress.edge) == 1 && length (attrNames ingress.origin) == 1;
          message = "nunix.ingress must register exactly one edge and one origin host.";
        }
      ];

      sops.secrets.ingress_wireguard_private_key = {
        key = "wireguard/ingress_private_key";
        owner = "systemd-network";
        mode = "0400";
        restartUnits = singleton "systemd-networkd.service";
      };

      systemd = {
        services.systemd-networkd.after = singleton "sops-install-secrets.service";

        network = {
          netdevs."40-${tunnel.interface}" = {
            netdevConfig = {
              Kind = "wireguard";
              Name = tunnel.interface;
              MTUBytes = tunnel.mtu;
            };

            wireguardConfig = {
              PrivateKeyFile = config.sops.secrets.ingress_wireguard_private_key.path;
              ListenPort = tunnel.port;
            };

            wireguardPeers = singleton ({ PublicKey = peer.publicKey; } // peer.config);
          };

          networks."40-${tunnel.interface}" = {
            matchConfig.Name = tunnel.interface;
            inherit address;

            networkConfig = {
              DHCP = "no";
              IPv6AcceptRA = false;
              LinkLocalAddressing = "no";
            };

            linkConfig.RequiredForOnline = "no";
          };
        };
      };
    };
in
{
  options.nunix.ingress = {
    edge = mkOption {
      type = attrsOf (submodule {
        options = {
          inherit publicKey;
          uplink = mkOption {
            type = str;
            description = "Public network interface that receives ingress traffic.";
          };
          publicIPv4 = mkOption {
            type = str;
            description = "Public IPv4 address the origin dials.";
          };
        };
      });
      default = { };
      description = "The ingress edge host, by inventory name. It gets the ingress-edge aspect.";
    };

    origin = mkOption {
      type = attrsOf (submodule {
        options = {
          inherit publicKey;
          tcpForwards = mkOption {
            type = attrsOf (submodule {
              options = {
                port = mkOption {
                  type = port;
                  description = "Public TCP port on the edge.";
                };
                originPort = mkOption {
                  type = port;
                  description = "Port on the origin's tunnel address; the service must accept PROXY protocol v2.";
                };
              };
            });
            default = { };
            example.smtp = {
              port = 25;
              originPort = 2525;
            };
            description = ''
              Extra public TCP ports the edge's HAProxy passes to the origin, besides 80 and 443.
              The geoip filter does not cover them.
            '';
          };
        };
      });
      default = { };
      description = "The ingress origin host, by inventory name. It gets the ingress-origin aspect.";
    };

    tunnel = mkOption {
      type = attrsOf raw;
      readOnly = true;
      description = "Fixed parameters of the ingress tunnel.";
      default = {
        interface = "wg-ingress";
        port = 51820;
        # Inner MTU; accommodates QUIC's 1280-byte datagrams and IP/UDP headers.
        mtu = 1380;
        edgeIPv4 = "10.253.43.1";
        originIPv4 = "10.253.43.2";
        edgeIPv6 = "fd42:6e75:6e69:443::1";
        originIPv6 = "fd42:6e75:6e69:443::2";
        # Policy routing table used only by the origin's tunnel source addresses.
        replyTable = 51820;
      };
    };
  };

  config.flake.modules.nixos = mkMerge [
    # Collectors: registered hosts import their end of the tunnel.
    (mapAttrs (_: _: { imports = singleton nixos.ingress-edge; }) ingress.edge)
    (mapAttrs (_: _: { imports = singleton nixos.ingress-origin; }) ingress.origin)

    {
      # The edge end: accepts public traffic on its uplink and forwards it into
      # the tunnel. QUIC is DNATed here; TCP is proxied by HAProxy (edge-proxy.nix).
      ingress-edge = {
        imports = singleton (endpointModule {
          peer = {
            inherit (origin) publicKey;
            config = {
              AllowedIPs = [
                "${tunnel.originIPv4}/32"
                "${tunnel.originIPv6}/128"
              ];
              RouteTable = "main";
            };
          };
          address = [
            "${tunnel.edgeIPv4}/32"
            "${tunnel.edgeIPv6}/128"
          ];
        });

        # Preserve IPv6 router discovery while forwarding.
        systemd.network.networks."40-${edge.uplink}".networkConfig.IPv6AcceptRA = true;

        networking = {
          firewall = {
            interfaces.${edge.uplink}.allowedUDPPorts = singleton tunnel.port;
            filterForward = true;
          };

          # No masquerade: conntrack reverses DNAT on replies routed through the edge.
          nftables.tables.ingress-quic = {
            family = "inet";
            content = /* nftables */ ''
              chain prerouting {
                type nat hook prerouting priority dstnat; policy accept;
                iifname "${edge.uplink}" fib daddr type local meta nfproto ipv4 udp dport 443 counter dnat ip to ${tunnel.originIPv4}:443
                iifname "${edge.uplink}" fib daddr type local meta nfproto ipv6 udp dport 443 counter dnat ip6 to [${tunnel.originIPv6}]:443
              }
            '';
          };
        };

        boot.kernel.sysctl = {
          "net.ipv4.ip_forward" = 1;
          "net.ipv6.conf.all.forwarding" = 1;
        };
      };

      # The origin end: dials the edge, serves the forwarded traffic, and routes
      # replies from tunnel addresses back through the edge.
      ingress-origin =
        { config, ... }:
        {
          imports = singleton (endpointModule {
            peer = {
              inherit (edge) publicKey;
              config = {
                AllowedIPs = [
                  "0.0.0.0/0"
                  "::/0"
                ];
                RouteTable = tunnel.replyTable;
                Endpoint = "${edge.publicIPv4}:${toString tunnel.port}";
                PersistentKeepalive = 25;
              };
            };
            address = [
              "${tunnel.originIPv4}/32"
              "${tunnel.originIPv6}/128"
            ];
          });

          # Only replies from tunnel addresses use the edge as their gateway.
          systemd.network.networks."40-${tunnel.interface}".routingPolicyRules = [
            {
              From = "${tunnel.originIPv4}/32";
              Table = tunnel.replyTable;
              Priority = 100;
            }
            {
              From = "${tunnel.originIPv6}/128";
              Table = tunnel.replyTable;
              Priority = 100;
            }
          ];

          networking.firewall = {
            # The authenticated peer carries Internet source IPs. Do not trust the
            # interface wholesale, and exempt only forwarded QUIC from strict RPF.
            extraReversePathFilterRules = /* nftables */ ''
              iifname "${tunnel.interface}" ip daddr ${tunnel.originIPv4} udp dport 443 accept
              iifname "${tunnel.interface}" ip6 daddr ${tunnel.originIPv6} udp dport 443 accept
            '';

            extraInputRules = /* nftables */ ''
              iifname "${tunnel.interface}" ip saddr ${tunnel.edgeIPv4} ip daddr ${tunnel.originIPv4} tcp dport { 80, 443 } accept
              ${concatStrings (
                mapAttrsToList (_: forward: ''
                  iifname "${tunnel.interface}" ip saddr ${tunnel.edgeIPv4} ip daddr ${tunnel.originIPv4} tcp dport ${toString forward.originPort} accept
                '') origin.tcpForwards
              )}
              iifname "${tunnel.interface}" ip daddr ${tunnel.originIPv4} udp dport 443 accept
              iifname "${tunnel.interface}" ip6 daddr ${tunnel.originIPv6} udp dport 443 accept
            '';
          };

          # The edge's HAProxy speaks PROXY protocol, over the tunnel or the tailnet.
          services.traefik.staticConfigOptions.entryPoints = mkIf config.services.traefik.enable (
            let
              proxyProtocol.trustedIPs = [
                hosts.${edgeName}.tailscale.ipv4
                tunnel.edgeIPv4
              ];
            in
            {
              web = { inherit proxyProtocol; };
              websecure = { inherit proxyProtocol; };
            }
          );
        };
    }
  ];
}
