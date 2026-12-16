# The guest's user environment, evaluated for Linux and built inside the VM: this
# Mac has no Linux builder, and the guest has its own Nix.
#
# `modules/guest/guest-pi.nix` overrides the two pi files crew-sandbox ships, so the guest's
# provider and model are the crew model from personal.nix rather than the module's
# DeepSeek default. Without it the gateway would forward to a vendor the operator
# may no longer hold a key for.
#
# The guest runs one architecture, so its packages resolve for that architecture
# directly rather than through a per-system table.
{
  inputs,
  personal,
}:
let
  pkgs = inputs.nixpkgs.legacyPackages.aarch64-linux;
in
inputs.home-manager.lib.homeManagerConfiguration {
  inherit pkgs;
  modules = [
    inputs.crew-sandbox.homeManagerModules.default
    ../modules/guest/guest-pi.nix
    ../modules/guest/guest-fleet.nix
  ];
  extraSpecialArgs = {
    inherit personal;
    # The fleet's tools. `check toolchain --expected-tools` asserts each of these
    # resolves under /nix/store, so a tool that arrives from the distribution or
    # /usr/local fails the gate rather than passing quietly.
    #
    # git and gh are here because a crewmate clones, commits and opens pull
    # requests; herdr is the pane server the first mate spawns into. herdr is not
    # in nixpkgs, so it comes from the pinned crew-tools set.
    extraPackages = [
      inputs.pi.packages.aarch64-linux.default
      pkgs.git
      pkgs.gh
    ]
    ++ builtins.attrValues (import ../nix/crew-tools/default.nix { inherit pkgs; });
  };
}
