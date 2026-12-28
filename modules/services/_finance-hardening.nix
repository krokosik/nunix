# Sandboxing shared by the finance services, which handle bank data: no disk, swap or
# core dumps, and no privileges.
{
  UMask = "0077";
  CapabilityBoundingSet = "";
  NoNewPrivileges = true;
  PrivateTmp = true;
  PrivateDevices = true;
  ProtectHome = true;
  ProtectSystem = "strict";
  ProtectProc = "invisible";
  ProcSubset = "pid";
  ProtectClock = true;
  ProtectHostname = true;
  ProtectKernelLogs = true;
  ProtectKernelModules = true;
  ProtectKernelTunables = true;
  ProtectControlGroups = true;
  RestrictNamespaces = true;
  RestrictRealtime = true;
  RestrictSUIDSGID = true;
  LockPersonality = true;
  MemoryDenyWriteExecute = true;
  SystemCallArchitectures = "native";
  SystemCallFilter = [
    "@system-service"
    "~@privileged @resources"
  ];
  MemorySwapMax = 0;
  LimitCORE = 0;
}
