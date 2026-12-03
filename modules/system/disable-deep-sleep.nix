{
  flake.modules.nixos.disable-deep-sleep = {
    boot.kernelParams = [
      "intel_idle.max_cstate=1"
      "processor.max_cstate=1"
    ];
  };
}
