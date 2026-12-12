{ inputs, ... }:
{
  flake.modules.nixos.ncro =
    { config, lib, ... }:
    let
      inherit (lib.lists) filter singleton;
      inherit (lib.modules) mkDefault mkIf;
      inherit (lib.strings) hasPrefix;
      proxyUrl = "http://${config.services.ncro.settings.server.listen}";
    in
    {
      imports = singleton "${inputs.ncro}/nix/module.nix";

      services.ncro = {
        enable = true;
        socketActivation = mkDefault true;

        settings = {
          server = {
            listen = mkDefault "127.0.0.1:${toString config.services.ncro.port}";
            cache_priority = mkDefault 20;
          };

          # Reuse the configured HTTP caches; gRPC stays a direct substituter.
          upstreams = mkDefault (
            map (url: {
              inherit url;
              nar_url_mode = "to_self";
            }) (filter (url: hasPrefix "https://" url) config.nix.settings.substituters)
          );

          cache = {
            db_path = "/var/lib/ncro/routes.db";
            nar_hedging = {
              enabled = true;
              delay = "1s";
              max_inflight = 2;
            };
          };

          discovery.enabled = false;
          mesh.enabled = false;
        };
      };

      # Prefer the proxy while retaining the original caches if it is unavailable.
      nix.settings.extra-substituters = singleton "${proxyUrl}?priority=${toString config.services.ncro.settings.server.cache_priority}";

      systemd.services.nix-daemon = mkIf config.services.ncro.socketActivation {
        wants = singleton "ncro.socket";
        after = singleton "ncro.socket";
      };
    };
}
