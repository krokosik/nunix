{
  flake.modules.nixos.packages =
    {
      pkgs,
      ...
    }:
    {
      # GENERAL SYSTEMWIDE PACKAGES
      environment.systemPackages = with pkgs; [
        curl
        dust
        efibootmgr
        exfatprogs
        ghostty.terminfo
        hwinfo
        jq
        libsecret
        pciutils
        python3
        rsync
        wget
        usbutils
      ];
    };
}
