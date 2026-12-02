{
  flake.modules.nixos.smartmon =
    {
      lib,
      ...
    }:
    let
      inherit (lib.strings) concatStringsSep;
    in
    {
      # SMARTMON
      services.smartd = {
        # These are smartd.conf directives, not CLI options. The AGENTS.md rule
        # about expanding short CLI options does not apply here.
        defaults.monitored = concatStringsSep " " [
          "-a"
          "-s (S/../.././01|L/../../6/02)"
          "-M daily"
        ];
      };
    };
}
