# VoxType speech-to-text. The client and the options stay in the legacy desktop
# module; this adds the server aspect and derives the server host from the
# workstations registry.
{ config, lib, ... }:
{
  flake.modules.nixos.voxtype-server = {
    nunix.voxtype.server.enable = true;
  };

  # Collector: every desktop learns which workstation runs the whisper-server
  flake.modules.nixos.desktop.nunix.voxtype.server.host = lib.head (
    lib.attrNames config.nunix.workstations
  );
}
