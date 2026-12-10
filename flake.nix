{
  description = "agentic-dev-env";

  inputs = {
    # Use `github:NixOS/nixpkgs/nixpkgs-26.05-darwin` to use Nixpkgs 26.05.
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";
    # Use `github:nix-darwin/nix-darwin/nix-darwin-26.05` to use Nixpkgs 26.05.
    nix-darwin.url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";

    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    nix-homebrew.url = "github:zhaofengli/nix-homebrew";

    # The one agent harness every first mate and crewmate runs. Its package brings
    # its own Node and model catalog, so `pi` and everything it needs come from
    # here, pinned by flake.lock instead of a global npm install.
    pi.url = "github:earendil-works/pi/stable";

    crew-sandbox = {
      # Pinned to a commit rather than v0.1.0: the tag predates `attach`, which the
      # `vm` target needs. Move this to a tag once one carries it.
      url = "github:aditya-sathish-rao/crew-sandbox/4137d8755db6e7d8fe2805d00c3af5548d4f16b4";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
        nix-darwin.follows = "nix-darwin";
      };
    };

    # The headless layer for a Mac with no keyboard, screen or person in front of
    # it: never sleep, start after a power cut, key-only sshd, and the automatic
    # sign-in that lets a launchd user agent start without anyone logging in.
    #
    # Pinned to a commit rather than a branch: the repository has no tagged
    # releases, and this module changes system settings with admin rights.
    headless = {
      url = "github:kunchenguid/headless/e9168b7977b39c488241fbfb62bbb12268cd2862";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nix-darwin.follows = "nix-darwin";
    };

    # Homebrew tap with the Automic Vault cask (it is not in homebrew-cask).
    # Pinned by flake.lock and installed as a declarative tap; see configuration.nix.
    automic-vault-tap = {
      url = "github:automic-vault/homebrew-isotopes";
      flake = false;
    };
  };

  outputs =
    {
      nix-darwin,
      home-manager,
      nix-homebrew,
      automic-vault-tap,
      nixpkgs,
      pi,
      crew-sandbox,
      headless,
      ...
    }:
    let
      identity = import ./identity.nix;
      piPackage = pi.packages.${builtins.currentSystem}.default;
      # Every personal value - model, provider, key secret, proxy upstream, GitHub
      # App id, firstmate fork - comes from one gitignored file, with an optional
      # per-host overlay merged over it on that host only. See nix/personal.nix.
      #
      # The host is the configuration name, the same one the modules receive as
      # hostName, so the loader never guesses which machine this is.
      personalFor = host: import ./nix/personal.nix { inherit host; };

      # The guest's home is one output, so it can only be built from one machine's
      # merged values. That machine is the one that runs the `vm` target, pinned
      # here for the same reason the placement table is; checks/invariants.nix
      # asserts that this host still runs it.
      guestHost = "mini";
      guestPersonal = personalFor guestHost;

      # Output attribute names must be pure: home-manager re-evaluates this flake
      # without --impure inside the guest, and builtins.currentSystem is not there.
      systems = [
        "aarch64-darwin"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system} system);

      # One builder for every machine. A host file imports the shared base and
      # adds only what is true of that machine; see docs/host-split-plan.md.
      # hostName is the configuration name, handed down so a module can pick the
      # per-host skill directory without reading the environment again.
      mkDarwin =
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
            personal = personalFor hostName;
          };
          modules = [
            nix-homebrew.darwinModules.nix-homebrew
            home-manager.darwinModules.home-manager
            crew-sandbox.darwinModules.default
            hostModule
          ];
        };

      # The guest's user environment, evaluated for Linux and built inside the VM:
      # this Mac has no Linux builder, and the guest has its own Nix.
      #
      # `nix/guest-pi.nix` overrides the two pi files crew-sandbox ships, so the
      # guest's provider and model come from personal.nix rather than the module's
      # DeepSeek default. Without it the gateway would forward to a vendor the
      # operator may no longer hold a key for.
      guestHome = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.aarch64-linux;
        modules = [
          crew-sandbox.homeManagerModules.default
          ./nix/guest-pi.nix
          ./nix/guest-fleet.nix
        ];
        extraSpecialArgs = {
          personal = guestPersonal;
          # The fleet's tools. `check toolchain --expected-tools` asserts each of
          # these resolves under /nix/store, so a tool that arrives from the
          # distribution or /usr/local fails the gate rather than passing quietly.
          #
          # git and gh are here because a crewmate clones, commits and opens pull
          # requests; herdr is the pane server the first mate spawns into. herdr is
          # not in nixpkgs, so it comes from the pinned crew-tools set.
          extraPackages = [
            pi.packages.aarch64-linux.default
            nixpkgs.legacyPackages.aarch64-linux.git
            nixpkgs.legacyPackages.aarch64-linux.gh
          ]
          ++ builtins.attrValues (
            import ./nix/crew-tools/default.nix {
              pkgs = nixpkgs.legacyPackages.aarch64-linux;
            }
          );
        };
      };

      # One builder for every machine. A host file imports the shared base and
      # adds only what is true of that machine; see docs/host-split-plan.md.
      primary = mkDarwin "primary" ./primary.nix;
      mini = mkDarwin "mini" ./mini.nix;

    in
    {
      # Same tools the checks need, so CI does not pick them up from a runner's
      # registry: nix develop --impure --command ./.githooks/check --all
      devShells = forAllSystems (
        systemPkgs: _: {
          default = systemPkgs.mkShell {
            packages = import ./tools.nix { pkgs = systemPkgs; };
          };
        }
      );

      # Buildable without switching the system, so CI can prove every pin.
      packages = forAllSystems (
        systemPkgs: system:
        {
          crew-tools = systemPkgs.buildEnv {
            name = "crew-tools";
            paths = builtins.attrValues (import ./nix/crew-tools/default.nix { pkgs = systemPkgs; });
          };

          crew-sandbox = crew-sandbox.packages.${system}.default;
        }
        // nixpkgs.lib.optionalAttrs (system == "aarch64-linux") {
          # Inside the guest, `nix run .#home-manager` needs no registry lookup.
          home-manager = home-manager.packages.aarch64-linux.home-manager;
        }
      );

      homeConfigurations."agent@aarch64-linux" = guestHome;

      # One builder for every machine. A host file imports the shared base and
      # adds only what is true of that machine; see docs/host-split-plan.md.
      darwinConfigurations = {
        inherit primary mini;
      };

      # Every invariant the flake asserts, one derivation per clause and one
      # message per failure; see checks/default.nix and checks/invariants.nix.
      # Only a Darwin system defines checks: the guest's gate runs inside the VM.
      checks = forAllSystems (
        systemPkgs: system:
        nixpkgs.lib.optionalAttrs (system == "aarch64-darwin") (
          import ./checks {
            pkgs = systemPkgs;
            inherit
              guestHome
              guestHost
              guestPersonal
              primary
              mini
              ;
          }
        )
      );
    };
}
