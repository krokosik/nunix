{
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (config.flake.modules) nixos;
  inherit (lib.attrsets) attrNames mapAttrs;
  inherit (lib.lists) head singleton;
  inherit (lib.modules) mkMerge;
  inherit (config.nunix) crowdsec;
  # Agents connect to the LAPI host's own tailnet route for the LAPI.
  lapiHost = head (attrNames crowdsec.lapi);
  lapiUrl = "${
    config.flake.nixosConfigurations.${lapiHost}.config.mkTraefikServices.crowdsec.fullHostname
  }/";
  secretspath = "${inputs.my-secrets}";
in
{
  config.flake.modules.nixos = mkMerge [
    # Collector: every registered agent imports the agent aspect.
    (mapAttrs (_: _: {
      imports = singleton nixos.crowdsec-agent;
    }) crowdsec.agents)

    {
      # A CrowdSec agent that reports to the central LAPI over the tailnet and
      # enforces its decisions with a local firewall bouncer. The LAPI registers
      # the machine and bouncer with the same sops credentials.
      crowdsec-agent =
        { config, lib, ... }:
        let
          inherit (lib.modules) mkForce;
        in
        {
          imports = singleton nixos.crowdsec;

          services = {
            crowdsec.settings.config.api = {
              server.enable = false;
              client.credentials_path = "/run/credentials/crowdsec.service/lapi_credentials.yaml";
            };

            crowdsec-firewall-bouncer = {
              # The LAPI is remote, so authenticate with a pre-shared key
              # instead of auto-registering against a local crowdsec service.
              registerBouncer.enable = mkForce false;
              secrets.apiKeyPath = config.sops.secrets.crowdsec_agent_bouncer_key.path;
              settings.api_url = lapiUrl;
            };
          };

          systemd.services.crowdsec.serviceConfig.LoadCredential = singleton "lapi_credentials.yaml:${
            config.sops.templates."lapi_credentials.yaml".path
          }";

          sops = {
            templates."lapi_credentials.yaml".content = /* yaml */ ''
              url: ${lapiUrl}
              login: ${config.services.crowdsec.name}
              password: ${config.sops.placeholder.crowdsec_agent_machine_password}
            '';

            secrets = {
              crowdsec_agent_machine_password = {
                sopsFile = "${secretspath}/server/secrets.yaml";
                key = "crowdsec/vps_machine_password";
                mode = "0400";
                restartUnits = singleton "crowdsec.service";
              };
              crowdsec_agent_bouncer_key = {
                sopsFile = "${secretspath}/server/secrets.yaml";
                key = "crowdsec/vps_bouncer_key";
                mode = "0400";
                restartUnits = singleton "crowdsec-firewall-bouncer.service";
              };
            };
          };
        };
    }
  ];
}
