{
  flake.modules.nixos.kicad = { pkgs, ... }: {
    # The stable overlay otherwise shadows KiCad's boolean argument.
    environment.systemPackages = with pkgs; [ (kicad.override { stable = true; }) ];
  };
}
