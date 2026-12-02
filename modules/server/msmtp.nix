{
  flake.modules.nixos.msmtp =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      msmtpdExe = getExe' pkgs.msmtp "msmtpd";
    in
    {
      users.groups.msmtp = { };

      environment.etc."aliases".text = /* conf */ ''
        root: ${config.constants.systemEmail}
        postmaster: root
        abuse: root
      '';

      sops.secrets.smtp_token = {
        key = "proton/smtp_token";
        mode = "0400";
        restartUnits = singleton "msmtpd.service";
      };

      programs.msmtp = {
        enable = true;
        setSendmail = true;
        defaults = {
          aliases = "/etc/aliases";
          port = 587;
          tls_trust_file = "/etc/ssl/certs/ca-certificates.crt";
          tls = true;
          auth = "login";
          tls_starttls = true;
        };
        accounts = {
          default = {
            host = "smtp.protonmail.ch";
            passwordeval = "cat /run/credentials/msmtp.service/smtp_token";
            user = "${config.networking.hostName}@${config.constants.publicDomain}";
            from = "${config.networking.hostName}@${config.constants.publicDomain}";
          };
        };
      };

      systemd.services = {
        msmtp.serviceConfig.LoadCredential = singleton "smtp_token:${config.sops.secrets.smtp_token.path}";

        # Local SMTP listener for apps that speak SMTP (e.g. authentik). Forwards
        # to the protonmail relay configured above via the same `programs.msmtp`
        msmtpd = {
          description = "Local SMTP relay (msmtpd → protonmail)";
          wantedBy = singleton "multi-user.target";
          serviceConfig = {
            Type = "simple";
            ExecStart = "${msmtpdExe} --port=2500";
            Restart = "on-failure";
            LoadCredential = singleton "smtp_token:${config.sops.secrets.smtp_token.path}";
          };
        };
      };
    };
}
