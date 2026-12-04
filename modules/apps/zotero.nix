{ inputs, ... }:
{
  flake.modules.homeManager.zotero =
    {
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.trivial) importJSON;
      # Use the same Python package set as the Zotero MCP flake. FastMCP 3
      # requires MCP SDK 1, while NixOS 26.11 provides SDK 2.
      zoteroPkgs = inputs.nixpkgs-zotero.legacyPackages.${pkgs.stdenv.hostPlatform.system};
      zoteroMcp = inputs.zotero-mcp.packages.${pkgs.stdenv.hostPlatform.system}.zotero-mcp;
      # The Zotero Agent chat panel. Upstream builds it only at release time, so
      # the wheel built from git has no .xpi in it.
      zoteroAgent = zoteroPkgs.callPackage (
        { buildNpmPackage, zip }:
        buildNpmPackage {
          pname = "zotero-agent";
          inherit ((importJSON "${inputs.zotero-mcp}/plugin/addon.json")) version;
          src = "${inputs.zotero-mcp}/plugin";
          npmDepsHash = "sha256-wuGc465q4FZaFMS5gMdssWFtQrSw682/PGMtRfgpDNo=";
          nativeBuildInputs = singleton zip;
          installPhase = /* bash */ ''
            runHook preInstall
            install -D --mode=0644 dist/zotero-agent.xpi "$out/zotero-agent.xpi"
            runHook postInstall
          '';
        }
      ) { };
    in
    {
      # `zotero-cli plugin` prints where the bundled .xpi is. Zotero has no way to
      # install a plugin from outside, so that last step stays manual.
      home.packages = [
        zoteroPkgs.zotero
        (zoteroMcp.overridePythonAttrs (old: {
          dependencies =
            (old.dependencies or [ ])
            ++ (with zoteroPkgs.python3Packages; [
              # Upstream's semantic extra, including local embedding support.
              chromadb
              sentence-transformers
              openai
              google-genai
              tiktoken
              # Upstream's pdf extra; scite uses requests from the base package.
              pymupdf
            ]);

          # Expose Scite alongside the usual tools unless the client chooses another set.
          makeWrapperArgs = (old.makeWrapperArgs or [ ]) ++ [
            "--set-default"
            "ZOTERO_MCP_TOOLSETS"
            "default,scite"
          ];

          pythonImportsCheck = (old.pythonImportsCheck or [ ]) ++ [
            "chromadb"
            "sentence_transformers"
            "openai"
            "google.genai"
            "tiktoken"
            "pymupdf"
            "zotero_mcp.scite_client"
          ];

          preBuild = (old.preBuild or "") + /* bash */ ''
            install -D --mode=0644 ${zoteroAgent}/zotero-agent.xpi src/zotero_mcp/chat_plugin/zotero-agent.xpi
          '';
        }))
      ];
    };
}
