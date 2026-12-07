# CUDA opt-in for services that need a cudaSupport package set. Inert unless a
# host imports it (litsearch-server does when its device is "cuda"). Never use
# `.override { cudaSupport = true; }` on the main package set: it changes the
# derivation hash, misses every binary cache and compiles for hours. Build from
# cudaPkgs instead, whose derivations the CUDA cache already holds.
{ inputs, ... }:
{
  flake.modules.nixos.cuda =
    { lib, pkgs, ... }:
    let
      inherit (lib.lists)
        all
        elem
        singleton
        toList
        ;
      system = pkgs.stdenv.hostPlatform.system;
    in
    {
      # The extra- forms keep cache.nixos.org and the substituters from nix.nix.
      nix.settings = {
        extra-substituters = singleton "https://cache.nixos-cuda.org";
        extra-trusted-public-keys = singleton "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=";
      };

      # Same nixpkgs as the system, so glibc matches. Unfree is allowed only for
      # the CUDA redistributables, leaving the allowlist in nix.nix untouched.
      _module.args.cudaPkgs = import inputs.nixpkgs {
        inherit system;
        config = {
          cudaSupport = true;
          allowUnfreePredicate =
            pkg:
            let
              licenses = toList (pkg.meta.license or [ ]);
            in
            # `all` holds for an empty list, so require licence metadata.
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
                "TensorRT EULA"
              ]
            ) licenses;
        };
        overlays = singleton inputs.litsearch.overlays.default;
      };
    };
}
