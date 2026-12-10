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
    # The agent harness every first mate and crewmate runs; its package brings its
    # own Node and model catalog, so pi comes from here, not a global npm install.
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
    # it: never sleep, survive a power cut, key-only sshd, and the automatic sign-in
    # a launchd user agent needs. Pinned to a commit because it changes admin settings.
    headless = {
      url = "github:kunchenguid/headless/e9168b7977b39c488241fbfb62bbb12268cd2862";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nix-darwin.follows = "nix-darwin";
    };

    # Homebrew tap with the Automic Vault cask, which is not in homebrew-cask.
    automic-vault-tap = {
      url = "github:automic-vault/homebrew-isotopes";
      flake = false;
    };
  };

  outputs =
    inputs@{
      nixpkgs,
      home-manager,
      crew-sandbox,
      ...
    }:
    let
      # Personal values live in one gitignored file, with an optional per-host
      # overlay merged over it on that host only; the host is the configuration
      # name, so the loader never guesses. See nix/personal.nix.
      personalFor = host: import ./nix/personal.nix { inherit host; };
      # The guest's home is one output, so it needs one machine's merged values:
      # the host that runs the `vm` target, which checks/invariants.nix asserts.
      guestHost = "mini";
      guestPersonal = personalFor guestHost;
      # Output names stay pure: home-manager re-evaluates this flake inside the guest.
      systems = [
        "aarch64-darwin"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system} system);

      identity = import ./identity.nix;
      mkDarwin = import ./lib/mk-darwin.nix { inherit inputs identity personalFor; };
      guestHome = import ./lib/guest-home.nix {
        inherit inputs;
        personal = guestPersonal;
      };
      primary = mkDarwin "primary" ./hosts/primary/default.nix;
      mini = mkDarwin "mini" ./hosts/mini/default.nix;
    in
    {
      # Same tools the checks need, so CI does not read them from a registry.
      devShells = forAllSystems (
        systemPkgs: _: {
          default = systemPkgs.mkShell { packages = import ./tools.nix { pkgs = systemPkgs; }; };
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
      darwinConfigurations = { inherit primary mini; };

      # One derivation per clause, one message per failure; Darwin only, since the
      # guest's gate runs inside the VM. See checks/default.nix.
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
