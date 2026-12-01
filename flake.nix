{
  description = "A simple NixOS flake with ZFS, Disko, and Home Manager";

  inputs = {
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    # Module framework for the dendritic flake layout
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    # Recursively imports every module file in a directory tree
    import-tree.url = "github:vic/import-tree";

    # TEMPORARY: Zotero only. Its Firefox ESR 140 base fails to compile on
    # nixos-26.05 as of 2026-11-29 (certverifier errors against newer NSS,
    # NixOS/nixpkgs#595119), so Hydra has no binary. This rev still has both
    # cached. Drop the input once `zotero` on nixpkgs is substitutable again.
    nixpkgs-zotero.url = "github:NixOS/nixpkgs/5b31ff946309736077f0c4ee23bb85d0a0a1c181";

    # TEMPORARY: Obsidian only. 1.15.1 crashes with Electron 45.4.1, which
    # nixos-unstable switched to on 2026-11-29. This is the unstable rev from
    # before that bump (Electron 45.3.4, cached). Drop the input once
    # `pkgs.unstable.obsidian` opens vaults again.
    nixpkgs-obsidian.url = "github:NixOS/nixpkgs/2786a2a72088ecf32aea5b3ec52099e6a7cff78f";

    nix-vscode-extensions = {
      url = "github:nix-community/nix-vscode-extensions";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Keep upstream's nixpkgs pin so packages match Numtide's binary cache.
    llm-agents.url = "github:numtide/llm-agents.nix";
    rea-flake.url = "github:Fractal-Tess/rea-flake";

    # zotero-cli, its agent skill and the source of the Zotero Agent plugin
    zotero-mcp = {
      url = "github:54yyyu/zotero-mcp";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    nix-flatpak.url = "github:gmodena/nix-flatpak/v0.8.0";

    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    deploy-rs = {
      url = "github:serokell/deploy-rs/v1.0.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    my-secrets = {
      url = "git+ssh://git@github-secrets/krokosik/nunix-secrets.git";
      flake = false;
    };

    # Its modules build their packages from our pkgs, so its own inputs are not needed
    nix-grpc-store = {
      url = "github:Mic92/nix-grpc-store/v1.0.0";
      flake = false;
    };

    # AGENT SKILLS
    grafana-skills = {
      url = "github:grafana/skills";
      flake = false;
    };

    context7-skills = {
      url = "github:upstash/context7";
      flake = false;
    };

    schematic-figure = {
      url = "github:lgwrightlab/schematic-figure";
      flake = false;
    };

    obsidian-skills = {
      url = "github:kepano/obsidian-skills";
      flake = false;
    };

    anthropic-skills = {
      url = "github:anthropics/skills";
      flake = false;
    };

    tutor-skills = {
      url = "github:bevibing/tutor-skills";
      flake = false;
    };

    janestreet-skills = {
      url = "github:janestreet/agent_skills";
      flake = false;
    };

    mattstruble-skills = {
      url = "github:mattstruble/skills";
      flake = false;
    };

    omegaice-dotfiles = {
      url = "github:Omegaice/dotfiles/7da4fd604abc50f9165da02beaa154377c3f5cf6";
      flake = false;
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "github:nix-community/stylix/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dms = {
      url = "github:duxlabs-dev/dux-shell/v2.1.2";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dms-plugin-registry = {
      url = "github:duxlabs-dev/dux-plugin-registry";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dux-files = {
      url = "github:duxlabs-dev/dux-files/v2.1.2";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dsearch = {
      url = "github:duxlabs-dev/dux-search/v2.1.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dank-greeter = {
      url = "github:duxlabs-dev/dux-greeter/v2.1.2";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    voxtype.url = "github:peteonrails/voxtype/v1.1.1";

    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs = {
        nixpkgs.follows = "nixpkgs-unstable";
        home-manager.follows = "home-manager";
      };
    };

    nixflix = {
      url = "github:kiriwalawren/nixflix/v3.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    niks3 = {
      url = "github:Mic92/niks3/v1.19.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    split-pro = {
      # TODO: back to a release tag once the next release includes oss-apps/split-pro#826
      # (flake module without meta.doc, pg_read_all_settings grant).
      url = "github:oss-apps/split-pro/1a27b48e3cc95ffad5d329186f7142cb1f09e97d";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lazyvim.url = "github:pfassina/lazyvim-nix";

    inventor.url = "github:krokosik/Autodesk-Inventor-for-Nix/v0.4.1";

    # Native NixOS module for authentik (server, worker, outposts).
    # Upstream warns against overriding nixpkgs via follows because
    # python deps in the lockfile are pinned together; let it use its
    # own locked nixpkgs.
    authentik-nix.url = "github:nix-community/authentik-nix/version/2026.8.5";
  };

  outputs =
    {
      self,
      nixpkgs,
      ...
    }@inputs:
    let
      inherit (self) outputs;
      inherit (nixpkgs.lib) nixosSystem;
      inherit (nixpkgs.lib.lists) singleton;
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      # Helper function to create a nixos system configuration
      mkSystem =
        {
          host,
          system ? "x86_64-linux",
        }:
        nixosSystem {
          modules = [
            {
              nixpkgs = {
                hostPlatform = system;
                overlays = singleton inputs.nix-vscode-extensions.overlays.default;
              };
              networking.hostName = host;
            }
            ./hosts/${host}/configuration.nix
          ];
          specialArgs = {
            inherit inputs outputs;
          };
        };
      rescueIso = nixosSystem {
        system = "x86_64-linux";
        modules = singleton ./iso/rescue.nix;
      };
      deployment = import ./deploy.nix {
        inherit inputs;
        inherit (self) nixosConfigurations;
      };
    in
    {
      nixosConfigurations = {
        osiris = mkSystem { host = "osiris"; };
        anubis = mkSystem {
          host = "anubis";
          system = "aarch64-linux";
        };
        horus = mkSystem { host = "horus"; };
        isis = mkSystem { host = "isis"; };
        lindbladian = mkSystem { host = "lindbladian"; };
      };

      formatter.x86_64-linux = pkgs.nixfmt-tree;

      inherit (deployment) deploy;

      checks.x86_64-linux = deployment.checks;

      packages.x86_64-linux.rescue-iso = rescueIso.config.system.build.isoImage;

      devShells.x86_64-linux.default = pkgs.mkShell {
        packages = with pkgs; [
          deploy-rs
          nixfmt
          nixd
          nh
          nix-prefetch
          just
          git
          openssl
        ];
      };
    };
}
