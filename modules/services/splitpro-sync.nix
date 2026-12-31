{
  flake.modules.nixos.splitpro-sync =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (lib.options) mkOption;
      inherit (lib.types)
        ints
        listOf
        nonEmptyStr
        str
        ;
      cfg = config.services.splitpro-sync;
      unit = "splitpro-sync.service";
      secret = name: config.sops.secrets.${name}.path;
      package = pkgs.callPackage ../../finance-ingest/package.nix { };
      categoryMap = {
        entertainment = "Entertainment";
        games = "Entertainment";
        movies = "Entertainment";
        music = "Entertainment";
        sports = "Sports & Fitness";
        food = "Food & Drink";
        diningOut = "Food & Drink";
        groceries = "Groceries";
        liquor = "Going Out";
        home = "Home Improvement";
        electronics = "Shopping";
        furniture = "Home Improvement";
        supplies = "Shopping";
        maintenance = "Home Improvement";
        mortgage = "Mortgage / Rent";
        rent = "Mortgage / Rent";
        pets = "Shopping";
        services = "Services";
        clothing = "Shopping";
        gifts = "Gifts & Donations";
        insurance = "Insurance";
        medical = "Healthcare";
        taxes = "Taxes";
        travel = "Travel";
        bicycle = "Transportation";
        bus = "Transportation";
        train = "Train";
        car = "Transportation";
        fuel = "Transportation";
        hotel = "Travel";
        parking = "Transportation";
        plane = "Travel";
        taxi = "Taxi";
        utilities = "Utilities";
        cleaning = "Services";
        electricity = "Utilities";
        gas = "Utilities";
        internet = "Internet";
        trash = "Trash";
        phone = "Utilities";
        water = "Utilities";
      };
    in
    {
      options.services.splitpro-sync = {
        splitproUrl = mkOption {
          type = str;
          default = "http://${config.services.split-pro.host}:${toString config.services.split-pro.port}";
          defaultText = "the local SplitPro listener";
          description = "Base URL of the SplitPro API the sync reads from.";
        };

        splitproPublicUrl = mkOption {
          type = str;
          default = config.services.split-pro.url;
          defaultText = "services.split-pro.url";
          description = "Base URL of the expense links written into Sure.";
        };

        sureUrl = mkOption {
          type = str;
          default = "http://127.0.0.1:${toString config.mkTraefikServices.sure.port}";
          defaultText = "the local Sure route's port";
          description = "Base URL of the Sure instance the expenses are booked in.";
        };

        accountPrefix = mkOption {
          type = nonEmptyStr;
          default = "SplitPro";
          description = ''
            Name of the manual Sure accounts that hold the balance with friends: one per
            currency, named the prefix alone or followed by a space and more, e.g.
            "SplitPro" in PLN and "SplitPro EUR" in EUR.
          '';
        };

        bankAccounts = mkOption {
          type = listOf nonEmptyStr;
          default = [ ];
          description = ''
            Names of the Sure accounts whose transactions are matched to my payments.
            Empty: every cash and credit card account.
          '';
        };

        since = mkOption {
          type = nonEmptyStr;
          example = "2027-01-01";
          description = ''
            First expense date to book one by one. Earlier expenses add up to one opening
            balance entry per currency, and their bank transactions are left alone.
          '';
        };

        matchDays = mkOption {
          type = ints.unsigned;
          default = 4;
          description = "How many days a bank transaction's date may differ from the expense date.";
        };

        unmatchedAfterDays = mkOption {
          type = ints.positive;
          default = 45;
          description = "After how many days a payment without a bank transaction is tagged unmatched.";
        };

        interval = mkOption {
          type = nonEmptyStr;
          default = "hourly";
          description = "When the sync runs, as a systemd calendar expression.";
        };
      };

      config = {
        systemd.services.splitpro-sync = {
          description = "Book SplitPro expenses in Sure";
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          environment.SPLITPRO_SYNC_CONFIG = (pkgs.formats.json { }).generate "splitpro-sync.json" {
            inherit (cfg)
              splitproUrl
              splitproPublicUrl
              sureUrl
              accountPrefix
              bankAccounts
              since
              matchDays
              unmatchedAfterDays
              ;
            inherit categoryMap;
            timeZone = config.time.timeZone;
          };
          serviceConfig = import ./_finance-hardening.nix // {
            Type = "oneshot";
            ExecStart = getExe' package "splitpro-sync";
            DynamicUser = true;
            LoadCredential = [
              "splitpro-api-key:${secret "splitpro_sync_splitpro_api_key"}"
              "sure-api-key:${secret "splitpro_sync_sure_api_key"}"
            ];
            # SplitPro and Sure on this host only.
            IPAddressAllow = "localhost";
            IPAddressDeny = "any";
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_INET"
              "AF_INET6"
            ];
            MemoryMax = "256M";
            TimeoutStartSec = 600;
          };
        };

        systemd.timers.splitpro-sync = {
          wantedBy = singleton "timers.target";
          timerConfig = {
            OnCalendar = cfg.interval;
            Persistent = true;
            RandomizedDelaySec = "5m";
          };
        };

        sops.secrets = {
          splitpro_sync_splitpro_api_key.key = "splitpro_sync/splitpro_api_key";
          # The Sure key of finance-ingest: both book into the same Sure user.
          splitpro_sync_sure_api_key.key = "finance_ingest/sure_api_key";
        };

        # A failed run leaves the unit failed, which SystemdUnitFailed reports.
        mkObservabilityServices.splitpro-sync = {
          units = singleton unit;
          logAlerts = singleton {
            alert = "SplitProSyncMismatch";
            interval = "5m";
            expr = /* logsql */ ''
              _time:10m _SYSTEMD_UNIT:="${unit}" "mismatch:"
              | stats by (_HOSTNAME) count() as events
              | filter events:>0
            '';
            labels = {
              severity = "warning";
              service = "splitpro-sync";
            };
            annotations.summary = "A SplitPro account in Sure no longer matches SplitPro's balance";
          };
        };
      };
    };
}
