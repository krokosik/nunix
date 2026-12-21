{
  flake.modules.homeManager.gparted =
    { pkgs, ... }:
    {
      home.packages = with pkgs; [ gparted ];
    };
}
