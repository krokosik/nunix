{
  flake.modules.nixos.horus =
    { lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      disko.devices = {
        disk.main = {
          type = "disk";
          device = "/dev/disk/by-id/nvme-eui.6479a77550c00745";
          content = {
            type = "gpt";
            partitions = {
              ESP = {
                size = "2G";
                type = "EF00";
                content = {
                  type = "filesystem";
                  format = "vfat";
                  mountpoint = "/boot";
                  mountOptions = [
                    "fmask=0077"
                    "dmask=0077"
                  ];
                };
              };

              root = {
                end = "-40G";
                content = {
                  type = "luks";
                  name = "cryptroot";
                  settings.allowDiscards = true;
                  content = {
                    type = "btrfs";
                    extraArgs = singleton "--force";
                    subvolumes = {
                      "/root" = {
                        mountpoint = "/";
                        mountOptions = [
                          "compress=zstd"
                          "noatime"
                        ];
                      };
                      "/home" = {
                        mountpoint = "/home";
                        mountOptions = [
                          "compress=zstd"
                          "noatime"
                        ];
                      };
                      "/nix" = {
                        mountpoint = "/nix";
                        mountOptions = [
                          "compress=zstd"
                          "noatime"
                        ];
                      };
                      "/var/log" = {
                        mountpoint = "/var/log";
                        mountOptions = [
                          "compress=zstd"
                          "noatime"
                        ];
                      };
                    };
                  };
                };
              };

              swap = {
                size = "100%";
                content = {
                  type = "luks";
                  name = "cryptswap";
                  settings.allowDiscards = true;
                  content.type = "swap";
                };
              };
            };
          };
        };
      };
    };
}
