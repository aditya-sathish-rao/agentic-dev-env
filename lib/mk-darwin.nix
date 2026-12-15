# One builder for every machine. A host file imports the shared base and adds only
# what is true of that machine; see docs/host-split-plan.md.
#
# hostName is the configuration name, handed down so a module can pick the per-host
# skill directory without reading the environment again. The personal loader takes
# the same name, so the per-host overlay resolves to this machine's file.
#
# The builder lives here rather than in flake.nix so that file is inputs plus calls:
# what a Darwin configuration is made of is a detail of the configuration, not of
# the flake's output set.
{
  inputs,
  identity,
  personalFor,
}:
let
  inherit (inputs)
    nix-darwin
    home-manager
    nix-homebrew
    crew-sandbox
    automic-vault-tap
    headless
    pi
    ;

  # The one agent harness every first mate and crewmate runs. Its package brings
  # its own Node and model catalog, so `pi` and everything it needs come from the
  # flake input, pinned by flake.lock instead of a global npm install. The platform
  # is the configuration's own, so a gate on a machine of another system evaluates
  # the Mac's package rather than asking for one that system cannot have.
  piPackage = pi.packages.${import ./target-system.nix}.default;
in
hostName: hostModule:
nix-darwin.lib.darwinSystem {
  specialArgs = {
    inherit
      identity
      piPackage
      crew-sandbox
      automic-vault-tap
      headless
      hostName
      ;
    inherit (inputs) hermes;
    personal = personalFor hostName;
  };
  modules = [
    nix-homebrew.darwinModules.nix-homebrew
    home-manager.darwinModules.home-manager
    crew-sandbox.darwinModules.default
    hostModule
  ];
}
