{
  flake.modules.nixos.fwupd = {
    # The real fwupd settings live in modules/system/bare-metal.nix.
    # Declared (empty) on every host so virtual machines keep the same unit set
    # they had when these settings were gated on isVirtual.
    systemd.services.fwupd-refresh = { };
  };
}
