{
  lib,
  buildDotnetModule,
  dotnetCorePackages,
  fetchFromGitHub,
  stdenvNoCC,
}:
buildDotnetModule (finalAttrs: {
  pname = "subbuzz";
  version = "1.5.1.0";

  # Includes the merged SubDL authentication and relative-redirect fix (PR #50).
  src = fetchFromGitHub {
    owner = "josdion";
    repo = "subbuzz";
    rev = "c3785f85837f0f881fd38c53956b93acfc29c8ee";
    hash = "sha256-puahhTZEpZ+Yz3G6AiVd6gsGOAlcKbtNTCAUi9ruEZo=";
  };

  projectFile = "subbuzz.jellyfin.12.csproj";
  dotnet-sdk = dotnetCorePackages.sdk_10_0;
  dotnet-runtime = dotnetCorePackages.runtime_10_0;
  runtimeId = dotnetCorePackages.systemToDotnetRid stdenvNoCC.hostPlatform.system;
  nugetDeps = ./deps.json;
  executables = [ ];
  dontPublish = true;

  installPhase = /* bash */ ''
    runHook preInstall
    mkdir --parents "$out"
    cp bin/jellyfin-12/Release/net10.0/${finalAttrs.runtimeId}/{subbuzz,SharpCompress}.dll "$out/"
    runHook postInstall
  '';

  passthru.pluginDirName = "subbuzz";
  meta = {
    description = "Jellyfin subtitle providers with the SubDL redirect fix";
    homepage = "https://github.com/josdion/subbuzz";
    license = lib.licenses.gpl3Only;
    platforms = lib.platforms.linux;
  };
})
