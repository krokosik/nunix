{ ... }:
{
  flake.modules.nixos.homepage =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) forEach;
    in
    {
      # Minimal website to satisfy Google's OAuth homepage, privacy policy, and terms requirements.
      services.nginx = {
        enable = true;

        virtualHosts."homepage.${config.constants.publicDomain}" = {
          listen = forEach [ "127.0.0.1" "[::1]" ] (addr: {
            inherit addr;
            port = config.mkTraefikServices.homepage.port;
          });

          root = pkgs.callPackage (
            { runCommand }:
            runCommand "homelab-homepage" { } /* bash */ ''
              mkdir --parents "$out"
              cp ${./oauth-pages}/*.html ${./oauth-pages}/style.css "$out/"
            ''
          ) { };
        };
      };

      mkTraefikServices.homepage = {
        port = 8088;
        public = true;
        chain = [ "middlewares-crowdsec-bouncer" ];
        subdomain = "home";
        botChallenge = true;
      };
    };
}
