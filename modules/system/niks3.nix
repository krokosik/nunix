{ inputs, ... }:
{
  flake.modules.nixos.niks3 =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkDefault;
    in
    {
      imports = singleton inputs.niks3.nixosModules.niks3-auto-upload;

      sops.secrets.niks3_api_token = {
        sopsFile = "${inputs.my-secrets}/common/secrets.yaml";
        key = "niks3/api_token";
        owner = mkDefault "root";
        restartUnits = singleton "niks3-auto-upload.service";
      };

      services.niks3-auto-upload = {
        enable = false;
        serverUrl = "https://niks3.${config.constants.privateDomain}";
        authTokenFile = config.sops.secrets.niks3_api_token.path;
      };
    };
}
