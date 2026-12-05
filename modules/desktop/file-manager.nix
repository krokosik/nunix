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
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.strings) replaceStrings;
      pdfQmlImportPath = "${pkgs.qt6.qtwebengine}/${pkgs.qt6.qtbase.qtQmlPrefix}";
    in
    {
      imports = singleton config.flake.modules.nixos.file-manager-base;

      programs.dux-files = {
        enable = true;
        # Include the Qt PDF QML module used for file previews.
        package = pkgs.dux-files.overrideAttrs (old: {
          postInstall =
            replaceStrings
              [ "--prefix PATH" ]
              [
                "--prefix NIXPKGS_QT6_QML_IMPORT_PATH : ${pdfQmlImportPath} --prefix PATH"
              ]
              old.postInstall;
        });
        systemd.enable = true;
        portal.enable = true;
      };

      xdg.portal.config.hyprland."org.freedesktop.impl.portal.FileChooser" = singleton "dfiles";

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
