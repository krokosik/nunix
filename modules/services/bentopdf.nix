{ ... }:
{
  flake.modules.nixos.bentopdf =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      # BentoPDF - Privacy-first PDF toolkit
      # Image runs as UID 101; keep-id maps it onto the host `bentopdf` user.
      mkContainerServices.bentopdf = {
        uid = 2001;
        ctrUid = 101;
        port = 3023;
        containerPort = 8080;
      };

      virtualisation.oci-containers.containers.bentopdf = {
        image = "ghcr.io/alam00000/bentopdf-simple:v2.8.6@sha256:1a947a9d4ae515be27b381a2a1f8565d5fa33087c32abc2bb7a6754f83e95f4c";
        volumes = singleton "/var/lib/bentopdf:/config";
      };

      mkTraefikServices.bentopdf = {
        port = config.mkContainerServices.bentopdf.port;
        public = true;
        subdomain = "pdf";
        botChallenge = true;
      };

      mkAuthentik.forwardAuthApps.bentopdf = {
        displayName = "PDF";
        accessGroup = "users";
        displayGroup = "Apps";
        host = config.mkTraefikServices.bentopdf.fullHostname;
      };

      mkObservabilityServices.bentopdf = {
        units = singleton config.mkContainerServices.bentopdf.serviceUnit;
        probes.public = {
          url = config.mkTraefikServices.bentopdf.fullHostname;
          module = "http_reachable";
        };
      };

      mkObservability.inactiveAlertUnits = config.mkObservabilityServices.bentopdf.units;
    };
}
