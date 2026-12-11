# The template for a machine this repository does not configure yet.
#
# Copy this directory to hosts/<name>/ and follow docs/guides/add-a-machine.md,
# which walks the rest: the skills directory, the flake output, the three lists
# that still name the machines, and the rebuild.
#
# What belongs here is what is true of every Mac this repository configures, and
# nothing else. Anything personal - a provider, a repository, a hostname, a
# secret's name - comes from personal.nix and personal.<name>.nix through the
# builder in lib/mk-darwin.nix. A value written here would be copied onto every
# machine made from this file and committed to a public repository, which is why
# checks.aarch64-darwin.add-a-machine-template reads this text and fails on one.
#
# checks.aarch64-darwin.add-a-machine-template-evaluates evaluates this file as a
# host, so a module that moves or an option that disappears fails the gate instead
# of stranding the next person who copies it. This file is not itself a
# darwinConfiguration: it is nobody's machine.
{
  imports = [
    # The shared base every Mac imports: macOS defaults, fonts, Homebrew, the
    # operator's home, and the crew's own wiring.
    ../../modules/darwin/configuration.nix
    ../../modules/darwin/tailscale.nix
    ../../modules/darwin/crew-targets.nix
    ../../modules/darwin/crew-sandbox.nix
    ../../modules/home/home-manager.nix
  ];

  # Where the crew runs. `host` is the operator's own macOS account, which is
  # what a Mac someone sits at runs; add `vm` on a machine that also runs the
  # Lima guest. A module that belongs to one target gates on this, so naming only
  # the targets that are true of this machine keeps the rest out of it.
  crew.targets = [ "host" ];

  # What only this machine installs. Homebrew is additive, so deleting an entry
  # does not uninstall it; run `brew uninstall` for that. A tap that is not in
  # homebrew-cask is a flake input owned by nix-homebrew, not a line here. Casks
  # are this machine's apps, so nothing here ships to another machine.
  # homebrew.casks = [ "wezterm" ];
}
