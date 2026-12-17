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
      # Pinned to a commit rather than v0.1.0: the only tag predates `attach`, which
      # the `vm` target needs, and every change since. Move this to a tag once one
      # carries the current main.
      url = "github:aditya-sathish-rao/crew-sandbox/f4ff2708f552dc006c65f5f05a807120a6c356b9";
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

    hermes.url = "github:NousResearch/hermes-agent";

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
      # The primary host's values, handed to the checks so the host-side model
      # rows can read the rendered host files back against the personal values
      # they were generated from (checks/invariants.nix).
      primaryPersonal = personalFor "primary";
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
      # The add-a-machine template, built as a host so checks/ can evaluate it and
      # a template that no longer imports what exists fails the gate instead of
      # rotting quietly. It is not a darwinConfiguration: it is nobody's machine,
      # and no output names it. The name handed to the builder is `primary`
      # because modules/home/home.nix links home/.agents/skills-<hostName>, and the
      # template has no skills directory of its own; everything a new host gets
      # from this repository is still evaluated.
      template = mkDarwin "primary" ./hosts/_template/default.nix;
    in
    {
      # Same tools the checks need, so CI does not read them from a registry.
      devShells = forAllSystems (
        systemPkgs: _: {
          default = systemPkgs.mkShell { packages = import ./tools.nix { pkgs = systemPkgs; }; };
        }
      );

      # The commands a person runs, as flake apps rather than a justfile: a fresh
      # machine has nix and nothing else, so the runner adds no tool to install
      # and no second copy of a command to keep in step.
      #
      # Each app is a thin wrapper around the script or nix invocation that
      # already owns the behaviour, so the app cannot drift from it. The checkout
      # is resolved when the app runs, not when it is built: the app is executed
      # from the store copy of this flake, while every one of these has to act on
      # the working tree the person is standing in.
      #
      # An app is the command text, or an attrset adding `runtimeInputs`: extra
      # tools the script that owns the behaviour shells out to and a fresh machine
      # has no other way to get.
      apps = forAllSystems (
        systemPkgs: _:
        nixpkgs.lib.mapAttrs
          (
            name: spec:
            let
              command = if builtins.isAttrs spec then spec.command else spec;
              runtimeInputs = [
                systemPkgs.git
              ]
              ++ (if builtins.isAttrs spec then spec.runtimeInputs or [ ] else [ ]);
              runner = systemPkgs.writeShellApplication {
                inherit name runtimeInputs;
                text = ''
                  repo=$(git rev-parse --show-toplevel 2>/dev/null) || {
                    echo "${name}: run this from inside the agentic-dev-env checkout" >&2
                    exit 2
                  }
                  cd "$repo"
                  ${command}
                '';
              };
            in
            {
              type = "app";
              program = "${runner}/bin/${name}";
            }
          )
          {
            # Provision a fresh machine or re-apply changes. --mini picks the headless
            # Mac mini; with no flag this is the primary Mac.
            rebuild = ''exec ./rebuild.sh "$@"'';

            # With no arguments, the gate CI runs: every tracked file, the identity
            # and doc checks, and a flake evaluation. --staged is the hook's mode.
            check = ''
              if [[ $# -eq 0 ]]; then
                set -- --all
              fi
              exec nix develop --impure --command ./.githooks/check "$@"
            '';

            # The only writer of nix/crew-tools/pins.nix: update-pins <tool> [version].
            update-pins = ''exec ./nix/crew-tools/update.sh "$@"'';

            # The mini's health check. The script reads the guest's state through
            # limactl and parses lima's and tailscale's JSON, and neither lima nor
            # jq is on a fresh machine's PATH, so the app supplies both.
            verify-mini = {
              command = ''exec ./scripts/verify-mini.sh "$@"'';
              runtimeInputs = [
                systemPkgs.lima
                systemPkgs.jq
              ];
            };

            # Record this machine as known-good: an annotated tag on HEAD, made
            # only when `nix run .#verify-mini` and `nix run .#check -- --all`
            # both passed. It runs both itself or records supplied exit codes, so
            # it needs no tool beyond the ones the runner already supplies.
            tag-known-good = ''exec ./scripts/tag-known-good.sh "$@"'';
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

      # One derivation per clause, one message per failure. Every row compares settled
      # values, so every system can assert them: the gate on aarch64 Linux builds these
      # without a Darwin builder, which is why the required check no longer waits on a
      # macOS runner. The checks that do need a Darwin builder are named in
      # checks/default.nix. See ADR-0019.
      checks = forAllSystems (
        systemPkgs: _:
        import ./checks {
          pkgs = systemPkgs;
          inherit
            guestHome
            guestHost
            guestPersonal
            primary
            primaryPersonal
            mini
            template
            ;
        }
      );
    };
}
