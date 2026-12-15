# The headless Mac mini that runs the crew.
#
# It imports the same base as hosts/primary/default.nix, so the two machines stay identical
# until something actually differs. What differs is that nobody sits at this
# machine: the crew runs in the operator's account and in the Lima guest.
#
# The headless layer is `kunchenguid/headless`, pinned in flake.nix. It is a module
# rather than a one-off script so a rebuild reproduces the machine: never sleep,
# start after a power cut, key-only sshd, and the automatic sign-in that lets a
# launchd user agent start without anyone logging in.
#
# Automatic sign-in needs FileVault off. That is the Phase 3 decision recorded in
# docs/host-split-plan.md: the mini holds no personal data, so the trade is
# acceptable, and the alternative - a root-only encrypted secret with a non-vault
# backend in crew-sandbox - is not built.
{
  identity,
  headless,
  hermes,
  ...
}:
let
  # Hermes c19d236's pnpm store hash differs on Apple Silicon. Drop this
  # override when the upstream pin builds on aarch64-darwin.
  hermesPkgs = hermes.inputs.nixpkgs.legacyPackages.aarch64-darwin;
  hermesAgent = hermes.packages.aarch64-darwin.minimal.override {
    callPackage = hermesPkgs.newScope {
      fetchPnpmDeps =
        attrs:
        assert attrs.hash == "sha256-yTXKdx6TptAVSs7RJAe3wGVBnfvGR9lsGRs5FTuRcaM=";
        hermesPkgs.fetchPnpmDeps (
          attrs
          // {
            hash = "sha256-WaPtqbaaUfiEnl3hZYU+8PjNkOB5pxhKbM6TLaU+YOQ=";
          }
        );
    };
  };
in
{
  imports = [
    ../../modules/darwin/configuration.nix
    ../../modules/darwin/tailscale.nix
    ../../modules/darwin/crew-targets.nix
    ../../modules/darwin/crew-sandbox.nix
    ../../modules/home/home-manager.nix
    headless.darwinModules.default
  ];

  environment.systemPackages = [ hermesAgent ];

  # The host crew runs as the operator; the Lima guest supplies the isolation
  # boundary. There is no separate macOS worker account on this machine.
  crew.targets = [
    "host"
    "vm"
  ];

  # Nobody watches this machine, so an AGENTS.md, a skill, the pi wrapper or the
  # terminal config that a process could rewrite is a posture nobody is there to
  # notice. Copies in the store make them read-only, and an edit means a rebuild.
  # The laptop keeps the default, live links into its checkout.
  crew.liveLinks = false;

  # Both ways into this machine, switched on by hand on 2026-12-15 and declared
  # here so the health check fails if either changes. Key-only SSH is not the only
  # door: Screen Sharing authenticates with this same account's password, the
  # account whose login session holds the vault. Declaring a door is not switching
  # it; see modules/darwin/remote-access.nix and ADR-0018.
  remoteAccess = {
    remoteLogin = true;
    screenSharing = true;
  };

  headless = {
    # The operator's account is also where the host crew runs.
    user = identity.username;

    # Key-only sshd. The key is the operator's own, so the machine is reachable from
    # a client over Tailscale without a password. The module refuses to evaluate
    # with key-only ssh and no key, which is the assertion that catches a machine
    # nobody could sign in to.
    sshKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIITZVYpqPXZoxOLQ/7KgHPB5JDYmvc3/TYNDjkYejO5R operator@laptop"
    ];

    # Sign in on the machine's own screen at every start, so the crew-sandbox proxy
    # and broker - launchd *user* agents - start without anyone logging in. Needs
    # FileVault off; the module warns at activation when it is on.
    autoLogin = true;

    # Run the open-source daemon, which is the same one tailscale.nix declares.
    # This must be `true`, not `false`: the module assigns
    # `services.tailscale.enable = cfg.tailscale.enable` as a plain value, so a
    # `false` here beats tailscale.nix's `mkDefault true` and removes the
    # `tailscaled` daemon. The mini is reached only over Tailscale, so that would
    # lock the operator out of the machine.
    tailscale.enable = true;
  };
}
