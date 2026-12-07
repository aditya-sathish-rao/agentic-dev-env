# Formatters, linters and git, the tools the checks run. Installed for the user in
# home.nix and exposed as a dev shell so CI (and a machine without home-manager) runs
# the same ones.
{ pkgs }:
with pkgs;
[
  # The hook, its tests and `nix flake` itself call git before any tool runs. A Mac
  # whose only git is the Apple xcrun shim cannot supply one: the dev shell exports
  # DEVELOPER_DIR for the Nix Apple SDK, the shim looks for git under it, and there
  # is none there. Pin git here so the documented command works on that machine.
  git
  nixfmt
  shfmt
  stylua
  prettier
  taplo
  statix
  deadnix
  shellcheck
  selene
]
