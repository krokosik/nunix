{ inputs, ... }:
{
  imports = [ inputs.self.modules.homeManager.private-desktop ];
}
