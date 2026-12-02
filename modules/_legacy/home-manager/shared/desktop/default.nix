{ inputs, ... }:
{
  imports = [ inputs.self.modules.homeManager.shared-desktop ];
}
