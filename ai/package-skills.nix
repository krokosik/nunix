{
  lib,
  stdenvNoCC,
  installAgentSkills,
}:
{
  pname,
  src,
  names,
}:
let
  inherit (lib.lists) singleton;
  inherit (lib.strings) concatMapStringsSep escapeShellArg;
in
stdenvNoCC.mkDerivation {
  name = pname;
  inherit pname src;

  nativeBuildInputs = singleton installAgentSkills;

  dontUnpack = true;
  dontBuild = true;
  dontInstallAgentSkills = true;

  installPhase = /* bash */ ''
    runHook preInstall
    ${concatMapStringsSep "\n" (name: "installSkill ${escapeShellArg "${src}/${name}"}") names}
    runHook postInstall
  '';
}
