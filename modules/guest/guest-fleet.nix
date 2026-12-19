# The guest's crew, for the `vm` target.
#
# crew-sandbox's guest module gives the VM a user, a home and the harness. It does
# not give it the crew: the first mate's clone, its dispatch config, herdr and the
# `mate` alias are this repo's business, and they are the same ones the operator
# has on the host.
#
# The clone is pinned to `home/firstmate/expected-commit`, the same file rebuild.sh
# reads, so the guest and the host run the same firstmate. The pin is applied at
# clone time.
#
# Self-update is disabled inside the guest. The guest is a disposable boundary: a
# firstmate that fast-forwards itself would drift from the pin the host was built
# against, and the drift would be invisible until a crewmate behaved differently in
# one place than the other. The pin moves by rebuilding, not by updating in place.
#
# `/updatefirstmate` fetches `origin` by default, and also accepts an optional
# `config/self-update-source` naming any existing remote. A recorded guest run
# showed the default path skips with no `origin`, but naming the `upstream` remote
# in that file fast-forwarded the clone, so the module removes every remote and
# keeps the URL in `config/firstmate-upstream-url` only.
{
  config,
  lib,
  pkgs,
  personal,
  ...
}:
let
  pilotEnabled = personal.pilot.enable or false;

  # The same pin rebuild.sh reads. A single file, so the two cannot disagree.
  expectedCommit = lib.removeSuffix "\n" (builtins.readFile ../../home/firstmate/expected-commit);

  # The first mate's clone. It is a git checkout rather than a store path because
  # firstmate writes into its own tree: config/, state and the worktree pool all
  # live beside the code.
  firstmate = "${config.home.homeDirectory}/firstmate";

  # home-manager activation runs with a fixed PATH that does not include /usr/bin
  # or the new generation's packages, so a bare `git` is not found on a fresh
  # guest. Name the store path the guest's toolchain already installs.
  git = "${pkgs.git}/bin/git";

in
{
  # herdr arrives through `extraPackages` in flake.nix, not here: the guest module
  # is explicit that the fleet's tools come from the consumer, so this module names
  # no tool set of its own.

  # The guest's `.pi/agent/models.json` and `settings.json` are declared in
  # `modules/guest/guest-pi.nix` and nowhere else: that module `mkForce`s them so
  # they name the crew model personal.nix declares rather than crew-sandbox's
  # DeepSeek default.
  # Defining them here too would be dead weight, because mkForce replaces the
  # whole entry and the copy here never rendered.
  #
  # The dispatch config and supervision pins below follow the crew model for
  # the same reason guest-pi.nix does: the guest runs crewmates through the
  # host gateway, and the crew provider is the only provider the guest's pi
  # configures. A supervision pin naming the first mate's provider would point
  # the guest's supervision branch at a provider it has no route to.
  imports = [
    (import ../pilot.nix { enabled = pilotEnabled; })
  ];

  home = {
    file = {
      "firstmate/config/crew-dispatch.json".text = builtins.toJSON {
        shared_quota = true;
        default = [
          (import ../../lib/crew-profile.nix { inherit lib personal; })
        ];
      };
      "firstmate/config/supervision-branch-model".text =
        "${personal.crewModel.provider}/${personal.crewModel.name}";
      "firstmate/config/supervision-branch-effort".text =
        if pilotEnabled then
          personal.firstmateModel.supervision.thinkingLevel
        else
          personal.crewModel.thinkingLevel;
      # The upstream URL as configuration only: the guest clone carries no remote,
      # so /updatefirstmate has nothing to fetch from.
      "firstmate/config/firstmate-upstream-url".text = personal.firstmate.upstream;
    };

    # The clone itself. `git clone` refuses a non-empty directory, and activation has
    # already created firstmate/config/ for the files above, so the clone is made into
    # a temporary directory and moved into place. The pin is checked out detached and
    # then a branch is created on it, because firstmate's own guards skip a detached
    # HEAD.
    #
    # The clone is skipped when the tree is already a checkout, so a rebuild does not
    # throw away the guest's worktree pool.
    # Runs before linkGeneration, so the clone lands first and home-manager then
    # replaces the clone's own config/ files with the links above. The other order
    # would let the clone overwrite the links.
    activation.firstmateClone = lib.hm.dag.entryBefore [ "linkGeneration" ] ''
      fork=${lib.escapeShellArg personal.firstmate.fork}
      if [[ ! -d ${firstmate}/.git ]]; then
        if [[ -z $fork ]]; then
          echo "firstmate: personal.nix has no firstmate.fork; the guest has no clone." >&2
        else
          echo "firstmate: cloning $fork at ${expectedCommit}" >&2
          tmp=$(mktemp -d)
          run ${git} clone --quiet "$fork" "$tmp/firstmate"
          # -B rather than -c: the clone already has the default branch, so creating
          # it again would fail. -B moves it onto the pin and leaves HEAD attached,
          # which firstmate's own guards require.
          run ${git} -C "$tmp/firstmate" checkout --quiet -B main ${expectedCommit}
          run mkdir -p ${firstmate}
          run cp -R "$tmp/firstmate/." ${firstmate}/
          run rm -rf "$tmp"
        fi
      fi
    '';

    activation.firstmateNoSelfUpdate = lib.hm.dag.entryAfter [ "firstmateClone" ] ''
      for remote in origin upstream; do
        if ${git} -C ${firstmate} remote get-url "$remote" >/dev/null 2>&1; then
          run ${git} -C ${firstmate} remote remove "$remote"
        fi
      done
    '';
  };

  # `mate` is the operator's alias minus the vault: the guest has no `av`, so the
  # key cannot be injected here and the gateway supplies the model instead.
  programs.zsh = {
    enable = true;
    shellAliases = {
      mate = "(cd ~/firstmate && env FM_BACKEND=herdr pi)";
    };
  };

  # The guest does not link home/.agents/skills as a whole, so the graphify skill
  # is linked on its own. The binary arrives through `extraPackages` in flake.nix
  # with no edit here.
  home.file.".agents/skills/graphify".source = ../../home/.agents/skills/graphify;
}
