# The dedicated `crew` account, for the `user` target.
#
# A macOS account is the weakest of the three boundaries: it shares the kernel, the
# network and the process list with the operator. What it does buy is a separate
# home, a separate keychain and a separate set of file permissions, which is enough
# to keep the operator's vault, SSH keys and gh token out of a crewmate's reach.
#
# The account is deliberately not an administrator. It cannot install software, so
# Xcode and its licence are the operator's job (see docs/host-split-plan.md), and it
# cannot change the machine's security settings.
{
  config,
  lib,
  identity,
  ...
}:
let
  runsUser = builtins.elem "user" config.crew.targets;
in
{
  # A user/group definition is only a template; nix-darwin manages it when its
  # name is also listed in the corresponding known* option.
  users = {
    knownGroups = lib.optionals runsUser [ "crew" ];
    knownUsers = lib.optionals runsUser [ "crew" ];

    groups.crew = lib.mkIf runsUser {
      gid = 1001;
      description = "The crew account and the files it may read";
      # The operator is a member so the crew-sandbox proxy, which runs as the
      # operator's launchd user agent, can read /etc/crew-sandbox/model-token.
      # Without this the directory is root:crew 0750 and the proxy cannot traverse
      # it, so the gateway refuses to start.
      members = [ identity.username ];
    };

    users.crew = lib.mkIf runsUser {
      uid = 1001;
      gid = 1001;
      home = "/Users/crew";
      createHome = true;
      # A real shell, because the account is logged into: a crewmate runs pi, herdr
      # and git interactively. `/usr/bin/false` is for service accounts.
      shell = "/run/current-system/sw/bin/zsh";
      # Hidden from the login window. The account is reached over SSH or Screen
      # Sharing, not by picking it from a list at the console.
      isHidden = true;
    };
  };

  # The account's home config. Declared here rather than in the shared base because
  # only a machine with the `user` target has the account at all. `imports` must be
  # a list, so the gate wraps the attribute rather than its value.
  home-manager.users = lib.mkIf runsUser {
    crew.imports = [ ./crew-home.nix ];
  };
}
