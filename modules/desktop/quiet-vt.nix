{
  flake.modules.homeManager.quiet-vt = {
    # Suppress logs between greeter and dms
    systemd.user.settings.Manager = {
      LogTarget = "journal";
      ShowStatus = false;
    };
  };
}
