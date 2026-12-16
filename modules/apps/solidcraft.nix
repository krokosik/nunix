{ inputs, ... }:
{
  flake.modules.homeManager.solidcraft =
    {
      lib,
      options,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) genAttrs hasAttrByPath optionalAttrs;
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkMerge;

      # With thin LTO, a rustc job per core runs a 31 GB builder out of memory.
      # cargoBuildHook reads NIX_BUILD_CORES after preBuild, so cap it there.
      solidcraft =
        inputs.solidcraft.packages.${pkgs.stdenv.hostPlatform.system}.solidcraft.overrideAttrs
          (old: {
            preBuild = (old.preBuild or "") + /* bash */ ''
              export NIX_BUILD_CORES=$(( NIX_BUILD_CORES < 6 ? NIX_BUILD_CORES : 6 ))
            '';
          });

      # The skills call `solidcraft-cli` from PATH and read each other's
      # references, so they come from the same revision as the package.
      skillCollection = {
        pname = "solidcraft-skills";
        src = "${inputs.solidcraft}/skills";
        names = [
          "solidcraft-modeling"
          "solidcraft-editing"
          "solidcraft-checking"
          "solidcraft-mechanisms"
          "solidcraft-sheetmetal"
          "solidcraft-reporting"
        ];
      };
      skills = pkgs.callPackage ../../ai/package-skills.nix { } skillCollection;
    in
    {
      config = mkMerge [
        {
          home.packages = singleton solidcraft;

          # Auto mode bridges to a running app that allows agent connections and
          # otherwise starts a headless session.
          programs.mcp.servers.solidcraft = {
            command = getExe' solidcraft "solidcraft-cli";
            args = singleton "mcp";
          };
        }

        # Only users with `agent-skills` (the primary user, via private-common)
        # get the skills.
        (optionalAttrs (hasAttrByPath [ "nunix" "agentSkills" "sources" ] options) {
          nunix.agentSkills.sources = genAttrs skillCollection.names (
            name: "${skills}/share/skills/${skillCollection.pname}/${name}"
          );
        })
      ];
    };
}
