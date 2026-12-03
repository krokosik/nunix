{
  flake.modules.nixos.media-share = {
    # Osiris exports movies and TV as the NFSv4 root.
    # Mount on demand so that an unavailable server does not delay boot.
    fileSystems."/mnt/media" = {
      # Use the reserved LAN address; this export is LAN-only.
      device = "192.168.1.17:/";
      fsType = "nfs";
      options = [
        "nfsvers=4.2"
        "rw"
        "proto=tcp"
        "hard"
        "nosuid"
        "nodev"
        "_netdev"
        "nofail"
        "x-systemd.automount"
        "x-systemd.idle-timeout=600"
        "x-systemd.mount-timeout=15s"
      ];
    };
  };
}
