{
  imports = [
    ./services
    ../../modules/server
    ../../modules/server/ingress-wireguard.nix
    ../../modules/boot.nix
    ../../modules/zfs.nix
  ];

  mkObservability = {
    enable = true;
    monitoredUnits = [
      "vmagent.service"
      "vlagent.service"
      "systemd-journal-upload.service"
    ];
  };

  networking = {
    hostId = "98165cf2"; # head --bytes=4 /dev/urandom | od --address-radix=none --format=x4
    useNetworkd = true;
  };

  mkIngressWireguard = {
    enable = true;
    role = "edge";
    peerPublicKey = "luBECxE+b9Wuck66WXQdwzfRzUvlHqu8/goArANV+HU=";
  };

  # SWAP (ZRAM)
  zramSwap.enable = true;

  system.stateVersion = "26.05";
}
