# Hindsight's server from numtide's llm-agents, with its local models running
# on PyTorch's prebuilt CUDA wheels, plus the serving package for its decision
# model. Returns { hindsight, decision }.
{
  lib,
  stdenv,
  llmAgents,
}:
let
  inherit (lib.attrsets) genAttrs;
  inherit (lib.lists) all elem toList;
  inherit (lib.strings) getName;

  # numtide's own nixpkgs pin, so everything outside the torch stack matches
  # what they build and cache. torch and the CUDA redistributables are unfree;
  # this instance alone allows them, instead of the fleet-wide allowlist.
  cudaPkgs = import llmAgents.inputs.nixpkgs {
    inherit (stdenv.hostPlatform) system;
    config.allowUnfreePredicate =
      pkg:
      elem (getName pkg) [
        "torch"
        "triton"
      ]
      || (
        let
          licenses = toList (pkg.meta.license or [ ]);
        in
        # `all` holds for an empty list, so require license metadata.
        licenses != [ ]
        && all (
          license:
          license.free or false
          || elem (license.shortName or "") [
            "CUDA EULA"
            "cuDNN EULA"
            "cuSPARSELt EULA"
            "cuTENSOR EULA"
            "NCCL EULA"
          ]
        ) licenses
      );
  };

  # PyTorch's prebuilt CUDA wheels in place of the CPU build, so nothing
  # compiles CUDA. triton is swapped too: openai-whisper (via markitdown)
  # depends on it directly, and two tritons would clash.
  cudaPython = cudaPkgs.python3.override {
    # Swapping torch rebuilds everything above it locally. These three pull
    # whisper, torchaudio and PyTables builds in only for their tests, which
    # numtide already ran against the CPU torch.
    packageOverrides =
      _: prev:
      {
        torch = prev.torch-bin;
        triton = prev.triton-bin;
      }
      // genAttrs [
        "markitdown"
        "pdfplumber"
        "sentence-transformers"
      ] (name: prev.${name}.overridePythonAttrs { doCheck = false; });
  };
in
{
  # The package leaves out the local models to keep torch out of its closure;
  # add them back.
  hindsight =
    (cudaPkgs.callPackage "${llmAgents}/packages/hindsight/package.nix" {
      flake = llmAgents;
      python3 = cudaPython;
    }).overridePythonAttrs
      (old: {
        dependencies = old.dependencies ++ old.optional-dependencies.local-ml;
      });

  decision = cudaPython.pkgs.callPackage ./decision.nix { };
}
