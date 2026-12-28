{ ... }:
{
  flake.modules.nixos.nixflix =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) genAttrs;
      inherit (lib.generators) toJSON;
      inherit (lib.lists) head optionals singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.modules) mkForce mkIf;
      inherit (lib.strings)
        escapeShellArg
        optionalString
        substring
        toUpper
        ;
      curlExe = getExe pkgs.curl;
      grepExe = getExe pkgs.gnugrep;
      ipExe = getExe' pkgs.iproute2 "ip";
      natpmpcExe = getExe pkgs.libnatpmp;
      oidc = config.mkAuthentik.oidcApps.jellyfin;
      seerrOidc = config.mkAuthentik.oidcApps.seerr;
      flexibleHdProfile = {
        name = "Flexible HD";
        min_format_score = 0;
        reset_unmatched_scores.enabled = true;
        upgrade = {
          allowed = false;
          until_quality = "HD";
          until_score = 0;
        };
        qualities = singleton {
          name = "HD";
          qualities = [
            "Bluray-1080p"
            "WEBDL-1080p"
            "WEBRip-1080p"
            "HDTV-1080p"
            "Bluray-720p"
            "WEBDL-720p"
            "WEBRip-720p"
            "HDTV-720p"
          ];
        };
      };
      flexibleHdInstance = qualityType: trashIds: {
        quality_profiles = mkForce (singleton flexibleHdProfile);
        quality_definition = {
          type = mkForce qualityType;
          qualities = map (name: {
            inherit name;
            min = 5;
          }) (head flexibleHdProfile.qualities).qualities;
        };
        # Keep release-group and codec preferences from excluding compact encodes.
        custom_formats = singleton {
          trash_ids = trashIds;
          assign_scores_to = singleton {
            name = flexibleHdProfile.name;
            score = -10000;
          };
        };
        media_naming = null;
      };
    in
    {
      sops.secrets = {
        sonarr_api_key.key = "sonarr/api_key";
        sonarr_password.key = "sonarr/password";
        radarr_api_key.key = "radarr/api_key";
        radarr_password.key = "radarr/password";
        prowlarr_api_key.key = "prowlarr/api_key";
        prowlarr_password.key = "prowlarr/password";
        jellyfin_admin_password.key = "jellyfin/password";
        jellyfin_api_key.key = "jellyfin/api_key";
        qbittorrent_password.key = "qbittorrent/password";
        seerr_api_key.key = "seerr/api_key";
        tmdb_api_key.key = "tmdb/api_key";
        nixflix_wireguard_conf.key = "wireguard/nixflix_conf";
        opensubtitles_password.key = "opensubtitles/password";
        subdl_api_key.key = "subdl/api_key";
        subsource_api_key.key = "subsource/api_key";
      };

      sops.templates."seerr-oidc.json" = {
        owner = config.nixflix.seerr.user;
        mode = "0400";
        restartUnits = singleton "seerr.service";
        content = toJSON { } {
          main = {
            applicationUrl = config.mkTraefikServices.seerr.fullHostname;
            oidcLogin = true;
            localLogin = false;
            mediaServerLogin = false;
            newPlexLogin = false;
          };
          oidc.providers = singleton {
            slug = "authentik";
            name = "Authentik";
            issuerUrl = seerrOidc.issuerUrl;
            clientId = config.sops.placeholder.${seerrOidc.credentials.clientId.secretName};
            clientSecret = config.sops.placeholder.${seerrOidc.credentials.clientSecret.secretName};
            scopes = "openid profile email";
            newUserLogin = true;
          };
        };
      };

      nixflix = {
        # Temporary OIDC support from https://github.com/seerr-team/seerr/pull/2715.
        seerr.package = pkgs.seerr.overrideAttrs (
          final: old: {
            version = "3.5.2-oidc-e92f6de";
            src = pkgs.fetchFromGitHub {
              owner = "michaelhthomas";
              repo = "seerr";
              rev = "e92f6dee4e5c6b5ce77c5b6f6fcd4fda6ea99b42";
              hash = "sha256-WNFssbl4a+TK/5I46KxarewsLzXy2r/pdgNSxuKnH5A=";
            };
            pnpmDeps = old.pnpmDeps.overrideAttrs {
              inherit (final) src version;
              outputHash = "sha256-/Tnpnelc2EjWDrXC12NEtwk9wqlAXQpYJZ2CQ3G6z2M=";
            };
          }
        );

        enable = true;
        mediaDir = "/srv/media";
        downloadsDir = "${config.nixflix.mediaDir}/downloads";
        mediaUsers = singleton config.nunix.self.user;

        theme = {
          enable = true;
          name = "onedark";
        };

        postgres.enable = true;

        sonarr = {
          enable = true;
          config = {
            apiKey._secret = config.sops.secrets.sonarr_api_key.path;

            hostConfig = {
              authenticationMethod = "external";
              password._secret = config.sops.secrets.sonarr_password.path;
            };
          };
        };

        radarr = {
          enable = true;
          config = {
            apiKey._secret = config.sops.secrets.radarr_api_key.path;

            hostConfig = {
              authenticationMethod = "external";
              password._secret = config.sops.secrets.radarr_password.path;
            };
          };
        };

        prowlarr = {
          enable = true;
          config = {
            apiKey._secret = config.sops.secrets.prowlarr_api_key.path;

            hostConfig = {
              authenticationMethod = "external";
              password._secret = config.sops.secrets.prowlarr_password.path;
            };
            indexers = singleton {
              enable = true;
              name = "The Pirate Bay";
              apiurl = "apibay.org";
            };
          };
        };

        flaresolverr.enable = true;

        jellyfin = {
          enable = true;
          apiKey._secret = config.sops.secrets.jellyfin_api_key.path;
          users = {
            "${config.nunix.self.user}" = {
              mutable = true;
              policy.isAdministrator = true;
              password._secret = config.sops.secrets.jellyfin_admin_password.path;
            };
          };
          encoding = {
            # https://jellyfin.org/docs/general/administration/hardware-acceleration/
            hardwareAccelerationType = "qsv";
            allowHevcEncoding = true;
            # https://jellyfin.org/docs/general/administration/hardware-acceleration/intel/#configure-and-verify-lp-mode-on-linux
            enableIntelLowPowerH264HwEncoder = false;
            enableIntelLowPowerHevcHwEncoder = false;
          };
          network = {
            enableIPv6 = true;
          };
          system = {
            enableMetrics = false;
            metadataCountryCode = "PL";
          };
          plugins = {
            subbuzz = {
              enable = true;
              package = pkgs.callPackage ./_subbuzz/package.nix { };
              config = {
                EnableSubdlCom = true;
                EnableSubSource = true;
                SubdlApiKey._secret = config.sops.secrets.subdl_api_key.path;
                SubSourceApiKey._secret = config.sops.secrets.subsource_api_key.path;
              };
            };

            "SSO-OIDC-Authentication" = {
              enable = true;
              # The provider list replaces the stored one on every apply, which clears the
              # plugin's TOFU endpoint pins; they are re-pinned on the next login.
              config = {
                AutoCreateUsers = true;
                # Reuse existing accounts and watch history on their first OIDC login.
                MigrateLocalUsers = true;
                DefaultRoleName = "";
                ServerBaseUrl = config.mkTraefikServices.jellyfin.fullHostname;
                Providers = singleton {
                  ProviderId = "authentik";
                  DisplayName = "Authentik";
                  Enabled = true;
                  Authority = oidc.issuerUrl;
                  ClientId._secret = config.sops.secrets.${oidc.credentials.clientId.secretName}.path;
                  ClientSecret._secret = config.sops.secrets.${oidc.credentials.clientSecret.secretName}.path;
                  Scopes = "openid profile email";
                  RoleClaim = "groups";
                  UsernameClaim = "preferred_username";
                  ButtonColor = "#fd4b2d";
                  SyncDisplayName = false;
                  SyncProfileImage = false;
                  StrictAccessTokenValidation = true;
                };
                RoleMappings =
                  map
                    (role: {
                      RoleName = role;
                      ProviderFilter = "authentik";
                      IsAdmin = role == "admins";
                      EnableAllLibraries = true;
                      EnableMediaPlayback = true;
                      EnableRemoteAccess = true;
                      EnableTranscoding = true;
                      EnableContentDeletion = false;
                    })
                    [
                      "admins"
                      oidc.accessGroup
                    ];
              };
            };

            "Open Subtitles" = {
              enable = true;
              config = {
                Username = "krokosik";
                Password._secret = config.sops.secrets.opensubtitles_password.path;
              };
            };

            "Subtitle Extract" = {
              enable = true;
              config.ExtractionDuringLibraryScan = true;
            };

            # The sync engine is downloaded at runtime (runs through nix-ld): install it
            # once from Dashboard > LAPSE. Per-library auto sync is keyed by library
            # GUIDs, so it is enabled in the UI rather than here.
            LAPSE = {
              enable = true;
              # Replace the subtitle in place (with a .bak) instead of adding a second
              # ".shifted" track; low-confidence results still go to a sidecar.
              config.OutputMode = "OverwriteWithBackup";
            };

            "Intro Skipper".enable = true;

            # Required by SeerrFin to inject its UI into Jellyfin Web.
            "File Transformation".enable = true;

            # Scripts are declared here; ones added in the plugin's UI are replaced.
            "JavaScript Injector" = {
              enable = true;
              config.CustomJavaScripts = singleton {
                Name = "Audio profiles";
                Script = builtins.readFile ./jellyfin-audio-profiles.js;
                Enabled = true;
                RequiresAuthentication = true;
              };
            };

            # Requests go to Seerr as the viewer's linked Seerr user (X-Api-User),
            # so that user's permissions and quotas apply.
            SeerrFin = {
              enable = true;
              config = {
                JellyseerrUrl = "http://${config.nixflix.seerr.connectionAddress}:${toString config.nixflix.seerr.port}";
                ExternalJellyseerrUrl = config.mkTraefikServices.seerr.fullHostname;
                JellyseerrApiKey._secret = config.sops.secrets.seerr_api_key.path;
                TmdbApiKey._secret = config.sops.secrets.tmdb_api_key.path;
                SonarrUrl = "http://${config.nixflix.sonarr.connectionAddress}:${toString config.nixflix.sonarr.settings.server.port}";
                SonarrApiKey._secret = config.sops.secrets.sonarr_api_key.path;
                RadarrUrl = "http://${config.nixflix.radarr.connectionAddress}:${toString config.nixflix.radarr.settings.server.port}";
                RadarrApiKey._secret = config.sops.secrets.radarr_api_key.path;
              };
            };
          };

          libraries =
            let
              subtitleSettings = {
                subtitleFetcherOrder = [
                  "subbuzz"
                  "Open Subtitles"
                ];
                subtitleDownloadLanguages = [
                  "eng"
                  "pol"
                ];
                saveSubtitlesWithMedia = true;
                allowEmbeddedSubtitles = "AllowAll";
                # LAPSE re-times subtitles to the audio, so a release mismatch is fine.
                requirePerfectSubtitleMatch = false;
                skipSubtitlesIfAudioTrackMatches = false;
                skipSubtitlesIfEmbeddedSubtitlesPresent = true;
              };
            in
            {
              Shows = subtitleSettings;
              Movies = subtitleSettings;
            };

          # The OIDC plugin's automatic branding is done by its settings page in the
          # browser, and nixflix rewrites Branding on every restart, so the plugin's own
          # snippet is declared here instead. Its markers let the settings page see it
          # as installed. Based on `curl http://127.0.0.1:8096/sso/OIDC/LoginButtonSnippet`
          # with "Hide manual login" on, minus the Authentik Quick Connect link (Jellyfin's
          # own Quick Connect button stays). The password form is only hidden in the web
          # UI: other clients and the API still accept it, as a break-glass path.
          branding = {
            loginDisclaimer = /* html */ ''
              <!-- oidc-sso-buttons:start -->
              <div id="oidc-sso-buttons" class="readOnlyContent">
                <h1 class="sectionTitle oidc-sso-title">Please sign in</h1>
                <a class="raised button-submit block emby-button oidc-sso-btn" target="_self" data-provider="authentik" href="/sso/OIDC/Start/authentik"><span>Authentik</span></a>
              </div>
              <!-- oidc-sso-buttons:end -->
            '';

            # Preserve Nixflix's theme import when extending the default branding CSS.
            customCss =
              optionalString config.nixflix.theme.enable /* css */ ''
                @import url("https://theme-park.dev/css/base/jellyfin/${config.nixflix.theme.name}.css");
              ''
              + /* css */ ''
                /* oidc-sso-buttons:start */
                .readOnlyContent:has(#oidc-sso-buttons){display:flex;flex-direction:column}
                .readOnlyContent:has(#oidc-sso-buttons) .loginDisclaimerContainer{order:-1}
                .loginDisclaimerContainer:has(#oidc-sso-buttons),
                .loginDisclaimerContainer:has(#oidc-sso-buttons) .loginDisclaimer{display:block;width:100%;margin:0;padding:0}
                #oidc-sso-buttons{width:100%;margin:0}
                #oidc-sso-buttons a.oidc-sso-btn{display:flex;align-items:center;justify-content:center;width:100%;box-sizing:border-box;margin:0 0 .25em;padding:1.05em 1em;line-height:1;color:#fff;text-decoration:none;text-align:center}
                #oidc-sso-buttons a[data-provider="authentik"]{background-color:#fd4b2d;background-image:none}
                #oidc-sso-buttons a.oidc-sso-btn,#oidc-sso-buttons a.oidc-sso-btn span{color:#fff !important}
                #loginPage .manualLoginForm{display:none}
                #loginPage .readOnlyContent .btnForgotPassword{display:none}
                #oidc-sso-buttons .oidc-sso-title{margin:.25em 0 .35em;text-align:center}
                /* oidc-sso-buttons:end */
              '';
          };
        };

        # Real-time monitoring is off on the libraries, so let Sonarr and Radarr
        # tell Jellyfin to rescan after an import, rename or delete.
        notif.jellyfin.updateLibrary = true;

        seerr = {
          enable = true;
          apiKey._secret = config.sops.secrets.seerr_api_key.path;
          jellyfin.externalHostname = config.mkTraefikServices.jellyfin.fullHostname;
          radarr.Radarr = {
            hostname = config.nixflix.radarr.connectionAddress;
            port = config.nixflix.radarr.config.hostConfig.port;
            inherit (config.nixflix.radarr.config) apiKey;
            baseUrl = config.nixflix.radarr.config.hostConfig.urlBase;
            activeDirectory = head config.nixflix.radarr.mediaDirs;
            activeProfileName = flexibleHdProfile.name;
            isDefault = true;
          };
          sonarr.Sonarr = {
            hostname = config.nixflix.sonarr.connectionAddress;
            port = config.nixflix.sonarr.config.hostConfig.port;
            inherit (config.nixflix.sonarr.config) apiKey;
            baseUrl = config.nixflix.sonarr.config.hostConfig.urlBase;
            activeDirectory = head config.nixflix.sonarr.mediaDirs;
            activeAnimeDirectory = head config.nixflix.sonarr.mediaDirs;
            activeProfileName = flexibleHdProfile.name;
            activeAnimeProfileName = flexibleHdProfile.name;
            isDefault = true;
          };
          # radarr.Radarr.externalUrl = config.mkTraefikServices.radarr.fullHostname;
          # radarr.Sonarr.externalUrl = config.mkTraefikServices.sonarr.fullHostname;
          settings.users = {
            localLogin = false;
            mediaServerLogin = false;
            newPlexLogin = false;
            # Seerr Permission bitmask: REQUEST (32), like Seerr's own default.
            defaultPermissions = 32;
          };
        };

        vpn = {
          enable = true;
          wgConfFile = config.sops.secrets.nixflix_wireguard_conf.path;
          allowedIngress = [
            "192.168.1.0/24"
            "127.0.0.0/8"
            "10.0.0.0/8"
          ];
        };

        torrentClients.qbittorrent = {
          enable = true;
          vpn.enable = true;
          password._secret = config.sops.secrets.qbittorrent_password.path;
          serverConfig = {
            LegalNotice.Accepted = true;
            Preferences.WebUI = {
              Username = config.nunix.self.user;
              # nix run git+https://codeberg.org/feathecutie/qbittorrent_password -- -p <password>
              Password_PBKDF2 = "@ByteArray(zSiUF/IfzUjMGRs9AoMx7w==:Gmn3y62e6Md7R/Cjn9P5CDiVKBB4YrCXtGa+lHpV8rytNcOn097rUbpMJ32z/LVOdJVBPc233/QztLzY871zfQ==)";
            };
          };
        };

        maintainerr = {
          enable = true;
        };

        recyclarr = {
          # Temporarily disabled: sync can race Radarr startup during activation.
          enable = false;
          cleanupUnmanagedProfiles = {
            enable = false;
            managedProfiles = singleton flexibleHdProfile.name;
          };
          config = {
            sonarr.sonarr = flexibleHdInstance "series" [
              "ae575f95ab639ba5d15f663bf019e3e8" # Language: Not Original
              "85c61753df5da1fb2aab6f2a47426b09" # BR-DISK
              "fbcb31d8dabd2a319072b84fc0b7249c" # Extras
              "23297a736ca77c0fc8e70f8edd7ee56c" # Upscaled
            ];
            # The SQP size guide has no HDTV entries.
            radarr.radarr = flexibleHdInstance "movie" [
              "ed38b889b31be83fda192888e2286d83" # BR-DISK
              "0a3f082873eb454bde444150b70253cc" # Extras
              "bfd8eb01832d646a0a89c4deb46f8564" # Upscaled
            ];
          };
        };
      };

      mkObservability.inactiveAlertUnits = mkIf config.nixflix.enable (
        optionals config.nixflix.sonarr.enable (singleton config.systemd.services.sonarr.name)
        ++ optionals config.nixflix.radarr.enable (singleton config.systemd.services.radarr.name)
        ++ optionals config.nixflix.prowlarr.enable (singleton config.systemd.services.prowlarr.name)
        ++ optionals config.nixflix.flaresolverr.enable (
          singleton config.systemd.services.flaresolverr.name
        )
        ++ optionals config.nixflix.jellyfin.enable (singleton config.systemd.services.jellyfin.name)
        ++ optionals config.nixflix.seerr.enable (singleton config.systemd.services.seerr.name)
        ++ optionals config.nixflix.torrentClients.qbittorrent.enable (
          singleton config.systemd.services.qbittorrent.name
        )
        ++ optionals config.nixflix.maintainerr.enable (singleton config.systemd.services.maintainerr.name)
      );

      mkAuthentik = {
        oidcApps.seerr = {
          displayName = "Seerr";
          displayGroup = "Apps";
          accessGroup = "family";
          launchUrl = config.mkTraefikServices.seerr.fullHostname;
          redirectUris = singleton "${config.mkTraefikServices.seerr.fullHostname}/login";
        };

        oidcApps.jellyfin = {
          displayName = "Jellyfin";
          displayGroup = "Apps";
          accessGroup = "family";
          launchUrl = "${config.mkTraefikServices.jellyfin.fullHostname}/sso/OIDC/Start/authentik";
          redirectUris = singleton "${config.mkTraefikServices.jellyfin.fullHostname}/sso/OIDC/Callback/authentik";
        };

        forwardAuthApps =
          (genAttrs
            [
              "sonarr"
              "radarr"
              "prowlarr"
            ]
            (name: {
              displayName = toUpper (substring 0 1 name) + substring 1 (-1) name;
              displayGroup = "Arr";
              accessGroup = "admins";
            })
          )
          // {
            # The WebUI stays password-protected when accessed directly; the
            # proxy enforces the admins policy for the qbit hostname.
            qbittorrent = {
              displayName = "qBittorrent";
              displayGroup = "Arr";
              accessGroup = "admins";
              iconUrl = "https://raw.githubusercontent.com/homarr-labs/dashboard-icons/main/png/qbittorrent.png";
              host = config.mkTraefikServices.qbittorrent.fullHostname;
            };
          };
      };

      mkTraefikServices = {
        sonarr = {
          port = config.nixflix.sonarr.settings.server.port;
        };
        radarr = {
          port = config.nixflix.radarr.settings.server.port;
        };
        prowlarr = {
          port = config.nixflix.prowlarr.settings.server.port;
        };
        jellyfin = {
          public = true;
          port = config.nixflix.jellyfin.network.publicHttpPort;
          chain = singleton "chain-no-auth";
          # The Tizen 4.0 TV's web engine has no TLS 1.3
          tlsOptions = "tls12-compat";
        };
        seerr = {
          public = true;
          port = config.nixflix.seerr.port;
          chain = singleton "chain-no-auth";
        };
        qbittorrent = {
          host = config.nixflix.torrentClients.qbittorrent.connectionAddress;
          port = config.nixflix.torrentClients.qbittorrent.webuiPort;
          subdomain = "qbit";
        };
        maintainerr = {
          port = config.nixflix.maintainerr.port;
        };
      };

      # Ensure the NAT-PMP tool is available on the system
      environment.systemPackages = singleton pkgs.libnatpmp;

      systemd = {
        services = {
          seerr.preStart = /* bash */ ''
            settings=${escapeShellArg "${config.nixflix.seerr.dataDir}/settings.json"}
            temporary=$(${getExe' pkgs.coreutils "mktemp"} "$settings.XXXXXX")
            trap '${getExe' pkgs.coreutils "rm"} --force "$temporary"' EXIT
            if [ -f "$settings" ]; then
              ${getExe pkgs.jq} --slurpfile oidc ${config.sops.templates."seerr-oidc.json".path} \
                '. * $oidc[0]' "$settings" > "$temporary"
            else
              ${getExe' pkgs.coreutils "cp"} ${config.sops.templates."seerr-oidc.json".path} "$temporary"
            fi
            ${getExe' pkgs.coreutils "chmod"} 0600 "$temporary"
            ${getExe' pkgs.coreutils "mv"} "$temporary" "$settings"
          '';

          sonarr.unitConfig.RequiresMountsFor = singleton config.nixflix.mediaDir;
          radarr.unitConfig.RequiresMountsFor = singleton config.nixflix.mediaDir;
          jellyfin.unitConfig.RequiresMountsFor = singleton config.nixflix.mediaDir;
          qbittorrent.unitConfig.RequiresMountsFor = singleton config.nixflix.mediaDir;
          maintainerr.unitConfig.RequiresMountsFor = singleton config.nixflix.mediaDir;

          # vpn-confinement's wg-down deletes the namespace on a failed start but
          # cannot remove nonempty NAT chains. Clear those orphaned chains before
          # retrying, without touching unrelated iptables-nft or Docker rules.
          wg.serviceConfig.ExecStartPre = getExe (
            pkgs.writeShellApplication {
              name = "cleanup-stale-wg-nat";
              runtimeInputs = with pkgs; [
                iproute2
                iptables
              ];
              text = /* bash */ ''
                if ip netns list | ${getExe pkgs.gnugrep} --quiet '^wg\([[:space:]]\|$\)'; then
                  exit 0
                fi

                for tool in iptables ip6tables; do
                  for chain in wg-prerouting wg-postrouting; do
                    if "$tool" --table nat --list-rules "$chain" >/dev/null 2>&1; then
                      for parent in PREROUTING POSTROUTING; do
                        while "$tool" --table nat --check "$parent" --jump "$chain" 2>/dev/null; do
                          "$tool" --table nat --delete "$parent" --jump "$chain"
                        done
                      done

                      "$tool" --table nat --flush "$chain"
                      "$tool" --table nat --delete-chain "$chain"
                    fi
                  done
                done
              '';
            }
          );

          proton-port-forward = {
            description = "ProtonVPN Port Forwarding to qBittorrent";
            after = [
              "wg.service"
              "qbittorrent.service"
            ];
            wants = singleton "wg.service";

            serviceConfig = {
              Type = "oneshot";
            };

            script = /* bash */ ''
              GATEWAY="10.2.0.1"
              NETNS="wg"
              QBIT_URL="http://${config.nixflix.torrentClients.qbittorrent.connectionAddress}:${toString config.nixflix.torrentClients.qbittorrent.webuiPort}"

              # 1. Inject the specific route for ProtonVPN's NAT-PMP gateway
              # We use 'replace' so it doesn't fail if the route already exists from a previous run
              ${ipExe} netns exec $NETNS ${ipExe} route replace $GATEWAY/32 dev wg0

              # 2. Authenticate securely: curl reads the password directly from the SOPS file
              ${curlExe} --silent --cookie-jar /tmp/qbit_cookie.txt \
                --data-urlencode "username=${config.nunix.self.user}" \
                --data-urlencode "password@${config.sops.secrets.qbittorrent_password.path}" \
                "$QBIT_URL/api/v2/auth/login"

              # 3. Request UDP and TCP port mappings from ProtonVPN
              TCP_OUT=$(${ipExe} netns exec $NETNS ${natpmpcExe} -a 1 0 tcp 60 -g $GATEWAY)

              # 4. Extract the mapped public port
              PORT=$(echo "$TCP_OUT" | ${grepExe} --only-matching --perl-regexp 'Mapped public port \K\d+')

              if [ -n "$PORT" ]; then
                echo "Successfully mapped ProtonVPN port: $PORT"
                # 5. Push the new port to qBittorrent using the session cookie
                ${curlExe} --silent --cookie /tmp/qbit_cookie.txt --request POST "$QBIT_URL/api/v2/app/setPreferences" \
                  --data "json={\"listen_port\": $PORT}"
              else
                echo "Failed to acquire port from ProtonVPN."
                exit 1
              fi

              # Clean up the cookie
              rm --force /tmp/qbit_cookie.txt
            '';
          };
        };

        # Timer to fire the script every 45 seconds to keep the 60-second lease alive
        timers.proton-port-forward = {
          description = "Timer for ProtonVPN Port Forwarding";
          wantedBy = singleton "timers.target";
          timerConfig = {
            OnBootSec = "1min";
            OnUnitActiveSec = "45s";
          };
        };
      };
    };
}
