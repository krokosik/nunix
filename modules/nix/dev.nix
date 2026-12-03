_: {
  perSystem =
    { pkgs, ... }:
    {
      formatter = pkgs.nixfmt-tree;

      devShells.default = pkgs.mkShell {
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
