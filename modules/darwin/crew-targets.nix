# Which places the crew stack runs on this machine.
#
# The crew is one stack - herdr, the first mate, the crewmates and the worktree
# pool - and it is placed as a unit. There are two places it can live, and they
# differ only in where the boundary is:
#
#   host  the operator's own macOS account. No boundary: the stack runs with the
#         operator's files, gh token and network. This is the laptop.
#   vm    the Lima guest. The boundary is the guest kernel, nftables and the
#         proxy. No Apple builds, because Linux cannot run Xcode.
#
# A host file names the targets it serves; every module that belongs to one target
# gates on it with `lib.mkIf (builtins.elem "<target>" config.crew.targets)`. The
# default is `[ "host" ]`, which is what a single-Mac checkout is.
#
# See docs/host-split-plan.md for the per-target wiring and what each boundary
# actually stops.
{ lib, ... }:
{
  options.crew.targets = lib.mkOption {
    type = lib.types.listOf (
      lib.types.enum [
        "host"
        "vm"
      ]
    );
    default = [ "host" ];
    example = [
      "host"
      "vm"
    ];
    description = ''
      The places the crew stack runs on this machine. `host` is the operator's own
      account, and `vm` the Lima guest. A module that belongs to one target gates
      on it, so a host file names only what is true of that machine.
    '';
  };

  options.crew.liveLinks = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Whether this machine's home files stay live links into the checkout.

      `true`, the laptop's posture: each file in `modules/home/home.nix`'s link
      table is a store symlink pointing back into the checkout, so an edit there
      applies without a rebuild. `false`, the posture for a machine nobody watches:
      the same files are copies in the store, which no process running as the
      operator can rewrite, at the price of a rebuild for every edit. The files are
      `AGENTS.md`, the skills, the `pi` wrapper and the terminal configuration. See
      docs/guides/mini-bringup.md.
    '';
  };
}
