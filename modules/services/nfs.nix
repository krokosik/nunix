{ ... }:
{
  flake.modules.nixos.nfs =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.attrsets) genAttrs;
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkIf;
    in
    {
      services.nfs = {
        server = {
          enable = true;

          exports = {
            "/srv/nfs/media"."192.168.1.0/24" = [
              "ro"
              "sync"
              "root_squash"
              "no_subtree_check"
              "fsid=0"
              "sec=sys"
            ];
          }
          // genAttrs [ "/srv/nfs/media/movies" "/srv/nfs/media/tv" ] (path: {
            "192.168.1.0/24" = [
              "rw"
              "sync"
              "root_squash"
              "no_subtree_check"
              "mountpoint"
              "sec=sys"
              "fsid=${if path == "/srv/nfs/media/movies" then "1" else "2"}"
            ];
          });
        };

        settings = {
          nfsd = {
            vers3 = false;
            vers4 = true;
            udp = false;
            tcp = true;
          };

          # Use server-side group membership for the client's numeric UID.
          mountd.manage-gids = true;
        };
      };

      fileSystems = genAttrs [ "/srv/nfs/media/movies" "/srv/nfs/media/tv" ] (path: {
        device = "${config.nixflix.mediaDir}/${if path == "/srv/nfs/media/movies" then "movies" else "tv"}";
        fsType = "none";
        options = [
          "bind"
          "x-systemd.requires-mounts-for=${config.nixflix.mediaDir}"
        ];
      });

      systemd.tmpfiles.rules = singleton "d /srv/nfs/media 0755 root root -";

      systemd.services = {
        media-library-permissions = {
          description = "Repair media library access and inheritance";
          unitConfig.RequiresMountsFor = singleton config.nixflix.mediaDir;
          serviceConfig = {
            Type = "oneshot";
            UMask = "0002";
          };
          # Explicitly started by the administrator; never scan the library at boot.
          script = /* bash */ ''
            for directory in "${config.nixflix.mediaDir}/movies" "${config.nixflix.mediaDir}/tv"; do
              ${getExe' pkgs.acl "setfacl"} --recursive --physical --modify=group:media:rwX "$directory"
              ${getExe' pkgs.findutils "find"} "$directory" -type d -exec ${getExe' pkgs.acl "setfacl"} --modify=default:group:media:rwx {} +
            done
          '';
        };

        nfs-server.unitConfig.RequiresMountsFor = [
          config.nixflix.mediaDir
          "/srv/nfs/media/movies"
          "/srv/nfs/media/tv"
        ];

        # mountd starts before nfs-server runs exportfs, which creates etab.
        # Ensure the export table exists on the first start without truncating it.
        nfs-mountd.preStart = /* bash */ ''
          ${getExe' pkgs.coreutils "touch"} /var/lib/nfs/etab
        '';
      };

      networking.firewall.extraInputRules = mkIf config.services.nfs.server.enable /* nftables */ ''
        ip saddr 192.168.1.0/24 tcp dport 2049 accept comment "NFS media LAN"
      '';
    };
}
