# ZFS configs/backups
{
  flake.modules.nixos.zfs =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) attrValues filterAttrs;
      inherit (lib.lists) last singleton sort;
      inherit (lib.strings) match versionOlder;
      inherit (lib) tryEval;
      # Use unstable packages for better kernel support
      zfsPkgs = pkgs.unstable;
      zfsPackage = zfsPkgs.zfs_unstable;

      # Find latest available NixOS kernel compatible with ZFS
      zfsCompatibleKernelPackages = filterAttrs (
        name: kernelPackages:
        (match "linux_[0-9]+_[0-9]+" name) != null
        && (tryEval kernelPackages).success
        && (!kernelPackages.${zfsPackage.kernelModuleAttribute}.meta.broken)
      ) zfsPkgs.linuxKernel.packages;
      latestKernelPackage = last (
        sort (a: b: (versionOlder a.kernel.version b.kernel.version)) (
          attrValues zfsCompatibleKernelPackages
        )
      );
    in
    {
      boot = {
        # Note that this might jump back and forth as kernels are added or removed.
        kernelPackages = latestKernelPackage;

        supportedFilesystems = singleton "zfs";

        zfs = {
          package = zfsPackage;

          requestEncryptionCredentials = true;
          forceImportRoot = false;
          devNodes = "/dev/disk/by-id/";
        };
      };

      environment.systemPackages = with pkgs; [
        lzop
        mbuffer
        pv
      ];

      systemd.services.zfs-mount.enable = false;
      services.zfs.autoScrub = {
        enable = true;
        interval = "monthly";
      };
    };
}
