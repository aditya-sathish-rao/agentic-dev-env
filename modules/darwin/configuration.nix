{
  config,
  lib,
  pkgs,
  identity,
  automic-vault-tap,
  ...
}:

let
  # nix-homebrew.taps takes derivations; the flake input is a plain source tree.
  automic-vault-tap-src = pkgs.runCommandLocal "homebrew-isotopes" { } ''
    mkdir -p $out
    cp -R ${automic-vault-tap}/. $out
  '';
in
{
  # How this machine can be reached is part of what it declares, shared by every
  # Mac here so a door cannot be opened without a declaration the health command
  # reads. Both doors default to closed. See ADR-0018.
  imports = [ ./remote-access.nix ];

  # Determinate already manages the Nix daemon, so nix-darwin shouldn't.
  nix.enable = false;

  nixpkgs = {
    config.allowUnfree = true;
    # The flake is evaluated impurely (--impure), so by default this matches the
    # machine it runs on: aarch64-darwin on Apple Silicon, x86_64-darwin on Intel. A
    # gate on another system names the Darwin platform instead. See
    # lib/target-system.nix.
    hostPlatform = import ../../lib/target-system.nix;
  };

  fonts.packages = with pkgs; [
    nerd-fonts.hack
  ];

  users.users.${identity.username} = {
    home = identity.homeDirectory;
  };

  # `av scan` flags sudo without Touch ID. nix-darwin writes /etc/pam.d/sudo_local.
  security.pam.services.sudo_local.touchIdAuth = true;

  system = {
    primaryUser = identity.username;
    stateVersion = 6;
    defaults = {
      NSGlobalDomain = {
        AppleInterfaceStyle = "Dark";
        KeyRepeat = 2; # fast key repeat
        InitialKeyRepeat = 15; # short delay before repeat
        _HIHideMenuBar = true; # auto-hide the menu bar
        AppleShowAllExtensions = true;
      };
      dock.autohide = true;
      finder.FXPreferredViewStyle = "Nlsv"; # list view by default
      finder.CreateDesktop = false; # clean desktop
      trackpad.Clicking = true;
    };
  };

  nix-homebrew = {
    enable = true;
    user = identity.username;
    autoMigrate = true;
    # Taps are store symlinks instead of writable directories, so the tap on disk
    # is exactly the source tree flake.lock pins: `brew` cannot refresh it,
    # re-clone it over itself, or un-tap it. This also makes the `brew` wrapper
    # nix-homebrew generates export HOMEBREW_NO_AUTO_UPDATE=1 for every caller,
    # activation included, so nothing reaches the network to replace pinned taps.
    mutableTaps = false;
    taps = {
      # The key is the tap's directory under Library/Taps, and Homebrew looks a
      # tap up at `Taps/<user>/homebrew-<repo>`. A key without the `homebrew-`
      # prefix puts the pinned tree in a directory `brew` never reads, which is
      # why an immutable tap must be declared as it is cloned.
      #
      # This is the only declaration of the tap. Do not also add it to
      # `homebrew.taps`: that would be a second owner, and the Brewfile line can
      # clone the network tap over the pinned one. See ADR-0015.
      "automic-vault/homebrew-isotopes" = automic-vault-tap-src;
    };
  };

  system.activationScripts.setup-homebrew.text = lib.mkMerge [
    (lib.mkBefore ''
      # Converge the one state nix-homebrew's immutable branch cannot start from.
      # While `mutableTaps` was true, activation left a real Library/Taps
      # directory. The immutable branch synthesizes Taps as one store symlink and
      # its generated setup script aborts if a real directory is in the way, so
      # without this the first rebuild after the switch fails before Homebrew
      # runs. `autoMigrate` does not cover it: that only fires when a Homebrew
      # nix-homebrew did not install occupies Library/Homebrew, and it keeps
      # Library/Taps by design. Move the old directory aside once, keeping every
      # tap a human put there; the second run finds the store symlink and does
      # nothing. See ADR-0015.
      _taps=${lib.escapeShellArg (config.homebrew.prefix + "/Library/Taps")}
      _taps_is_pinned=false
      if [ -L "$_taps" ] && [[ "$(${pkgs.coreutils}/bin/readlink -f "$_taps")" == ${builtins.storeDir}/* ]]; then
        _taps_is_pinned=true
      fi
      if [ -e "$_taps" ] && [ "$_taps_is_pinned" = false ]; then
        _aside="$_taps.pre-nix-darwin"
        if [ -e "$_aside" ]; then
          _aside="$_aside.$(/bin/date +%Y%m%dT%H%M%S)"
        fi
        /bin/mv "$_taps" "$_aside"
        echo >&2 "setup-homebrew: moved the pre-nix-darwin taps to $_aside"
      fi
    '')
    # Prefix setup fixes the top-level Homebrew directories, but stale nested
    # locks under var/homebrew can still belong to an earlier user. Bundle runs
    # as homebrew.user, so restore ownership before it tries to install.
    (lib.mkAfter ''
      /usr/sbin/chown -R ${lib.escapeShellArg config.homebrew.user} \
        ${lib.escapeShellArg (config.homebrew.prefix + "/var/homebrew")}
    '')
  ];

  homebrew = {
    enable = true;
    onActivation = {
      # Additive, not exclusive. `zap` would delete every cask and formula this
      # file does not list, preferences included, which is wrong on a machine that
      # also holds apps this repo has no business pinning. Declared entries are
      # still installed; an entry REMOVED here has to be uninstalled by hand,
      # because activation no longer prunes. See ADR-0006.
      cleanup = "none";
      # No network and no version drift: activation installs what is missing and
      # leaves every installed version where it is. `upgrade = false` makes
      # nix-darwin pass `--no-upgrade`, and Homebrew bundle then skips an installed
      # cask before `--force` is ever consulted, so a tap bump alone does not
      # reach the app. The lock owns the tap source, not the running version.
      #
      # A tap bump is a flake update, the flake.lock diff reviewed, a rebuild,
      # and then one command by hand:
      #   brew upgrade --cask automic-vault/isotopes/automic-vault    # tap is newer
      #   brew reinstall --cask automic-vault/isotopes/automic-vault  # force it
      # The cask is `auto_updates true`, so the app can also move itself outside
      # this lock entirely. See ADR-0015.
      autoUpdate = false;
      upgrade = false;
      extraFlags = [ "--force" ];
    };

    # The tap is NOT declared here: nix-homebrew owns it in the block above.
    # A second declaration can clone the network tap over the pinned one.
    brews = [
      # herdr is NOT here: it is pinned in nix/crew-tools, so the guest can run the
      # same bytes without Homebrew. An existing Homebrew herdr is left alone by
      # activation (cleanup is "none"); `brew uninstall herdr` once by hand.
      #
      # Node comes from nixpkgs (home.nix) so the crew's CLIs and their runtime
      # are pinned together. An entry removed here is NOT uninstalled by
      # activation (see cleanup above): `brew uninstall node` once by hand.
      # `av harden gh` needs the signed isotope, and it conflicts with upstream gh
      "automic-vault/isotopes/gh-cli"
    ];
    casks = [
      "wezterm"
      # `av`: secrets custody, and the `mate` alias injects through it. Homebrew only
      # loads a third-party cask that is trusted, so trust this cask, not the tap.
      {
        name = "automic-vault/isotopes/automic-vault";
        trusted = true;
      }
    ];
  };
}
