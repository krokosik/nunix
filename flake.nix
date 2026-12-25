{
  description = "A simple NixOS flake with ZFS, Disko, and Home Manager";

  inputs = {
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

    # Module framework for the dendritic flake layout
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    # Recursively imports every module file in a directory tree
    import-tree.url = "github:vic/import-tree";

    nix-vscode-extensions = {
      url = "github:nix-community/nix-vscode-extensions";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Keep upstream's nixpkgs pin so packages match Numtide's binary cache.
    llm-agents.url = "github:numtide/llm-agents.nix";
    rea-flake.url = "github:Fractal-Tess/rea-flake";
    deslop-please.url = "github:deterministic-machines/deslop-please";

    # Literature search over the Obsidian vault: server, client and agent skill
    litsearch = {
      url = "github:krokosik/litsearch";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Parametric CAD app, headless CLI with an MCP server, and agent skills
    solidcraft = {
      url = "github:tangency-labs/solidcraft";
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
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Its modules build their packages from our pkgs, so its own inputs are not needed
    nix-grpc-store = {
      url = "github:Mic92/nix-grpc-store/v1.0.0";
      flake = false;
    };

    ncro = {
      url = "github:manic-systems/ncro/v2.4.0";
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
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "github:nix-community/stylix/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dms-plugin-registry = {
      url = "github:duxlabs-dev/dux-plugin-registry";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dsearch = {
      url = "github:duxlabs-dev/dux-search/v2.1.1";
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
      url = "github:kiriwalawren/nixflix/v7.0.0";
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
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } (
      inputs.import-tree [
        ./modules
        ./hosts
      ]
    );
}
