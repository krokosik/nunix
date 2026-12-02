# File manager: dux-files by default; Nautilus stays available as an alternative
# aspect (file-manager-nautilus) for hosts that want it.
{ config, ... }:
{
  flake.modules.nixos.file-manager-base =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.options) mkOption;
      inherit (lib.types) str;
    in
    {
      options.desktop.fileManager.desktopFile = mkOption {
        type = str;
        description = "Desktop entry of the selected file manager.";
      };

      config.home-manager.sharedModules = singleton {
        xdg.mimeApps.defaultApplications."inode/directory" = config.desktop.fileManager.desktopFile;
      };
    };

  flake.modules.nixos.file-manager =
    {
      inputs,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.modules) mkForce;
    in
    {
      imports = [
        config.flake.modules.nixos.file-manager-base
        inputs.dux-files.nixosModules.dux-files
      ];

      programs.dux-files = {
        enable = true;
        # Keep the Go and Qt runtime paired with upstream's supported nixpkgs.
        # The package wraps dfiles with bubblewrap, ffmpegthumbnailer and
        # poppler-utils on PATH, and includes the Qt PDF preview module.
        package = inputs.dux-files.packages.${pkgs.stdenv.hostPlatform.system}.default;
        systemd.enable = true;
        portal = {
          enable = true;
          preferred = true;
          desktop = "hyprland";
        };
      };

      # Upstream sets `path`, which pins PATH to quickshell and systemd's
      # defaults. Desktop entries use bare Exec names, so launching the default
      # app fails. Drop it to inherit the user manager's session PATH.
      systemd.user.services.dfiles.environment.PATH = mkForce null;

      services = {
        gvfs.enable = true;
        udisks2.enable = true;
      };

      desktop.fileManager.desktopFile = "dev.duxlabs.files.desktop";
    };

  flake.modules.nixos.file-manager-nautilus =
    { lib, pkgs, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = [ config.flake.modules.nixos.file-manager-base ];

      services = {
        gvfs.enable = true;
        udisks2.enable = true;
      };

      xdg.portal.extraPortals = singleton pkgs.xdg-desktop-portal-gtk;

      environment.systemPackages = with pkgs; [
        file-roller
        nautilus
        sushi
      ];

      desktop.fileManager.desktopFile = "org.gnome.Nautilus.desktop";
    };
}
