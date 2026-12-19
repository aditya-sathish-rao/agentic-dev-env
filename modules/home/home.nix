{
  config,
  crewTargets,
  crewLiveLinks,
  lib,
  pkgs,
  identity,
  piPackage,
  hostName,
  personal,
  ...
}:

let
  pilotEnabled = personal.pilot.enable or false;

  # rebuild.sh links the clone here, so the repo can be cloned anywhere.
  agenticDevEnv = "${config.home.homeDirectory}/.agentic-dev-env";

  # The crew runs in this account only where the machine names the `host` target.
  # A machine that names no target at all - a plain workstation - gets none of the
  # crew's own wiring, the same way crew-sandbox.nix withholds the system services.
  # The `vm` guest is a separate home configuration under nix/, not this file.
  runsHost = builtins.elem "host" crewTargets;

  # The crew's CLIs, pinned in nix/crew-tools. A separate seam from tools.nix so
  # the CI dev shell does not carry a second Node runtime, and named here so the
  # launchd agent below can point at one binary in the store.
  crewTools = import ../../crew-tools.nix { inherit pkgs; };

  # The model files are generated from personal.nix rather than linked, so the
  # providers, models and efforts are declared in exactly one place. There are
  # two model blocks because the first mate and the crew need not run the same
  # model: settings.json (the first mate's own defaults) follows
  # firstmateModel, while crew-dispatch.json names the crew model explicitly -
  # crewmates must not inherit settings.json's model. pi writes
  # lastChangelogVersion into settings.json, so a generated file is replaced on
  # every activation; that is the price of one source of truth.
  modelFiles = {
    ".pi/agent/settings.json" = {
      "$schema" = "https://pi.dev/schemas/settings.schema.json";
      defaultProvider = personal.firstmateModel.provider;
      defaultModel = personal.firstmateModel.name;
      defaultThinkingLevel = personal.firstmateModel.thinkingLevel;
    };
    "firstmate/config/crew-dispatch.json" = {
      shared_quota = true;
      default = [
        (import ../../lib/crew-profile.nix { inherit lib personal; })
      ];
    };
  };

  # The supervision branch triages fleet wakes, so it runs the cheaper model at the
  # lower effort while the captain's conversation keeps its own. It follows the
  # first mate's model (firstmateModel.supervision), not the crew's.
  # /supervision-model rewrites these files in place; run ./rebuild.sh to put
  # the pins back.
  supervisionFiles = {
    "firstmate/config/supervision-branch-model" =
      "${personal.firstmateModel.supervision.provider}/${personal.firstmateModel.supervision.name}";
    "firstmate/config/supervision-branch-effort" = personal.firstmateModel.supervision.thinkingLevel;
  };

  # The split model policy, as data for the runtime checks (the pi wrapper,
  # model-policy-check and the model-policy extension). Same personal blocks
  # as modelFiles above, plus the value each generated file must carry on
  # this machine, so a drifted settings.json, crew-dispatch.json or
  # supervision pin can be named against the values it drifted from. The
  # supervision model id is stripped of a redundant provider prefix: the
  # example writes it as provider/model, the live config as a bare id.
  supervisionModelName =
    let
      supervision = personal.firstmateModel.supervision;
      prefix = "${supervision.provider}/";
    in
    if lib.hasPrefix prefix supervision.name then
      builtins.substring (builtins.stringLength prefix) (builtins.stringLength supervision.name)
        supervision.name
    else
      supervision.name;
  firstmatePair = {
    provider = personal.firstmateModel.provider;
    model = personal.firstmateModel.name;
  };
  supervisionPair = {
    provider = personal.firstmateModel.supervision.provider;
    model = supervisionModelName;
  };
  crewPair = {
    provider = personal.crewModel.provider;
    model = personal.crewModel.name;
  };
  modelPolicy = {
    firstmate = firstmatePair;
    supervision = supervisionPair;
    crew = crewPair;
    settings = firstmatePair;
    dispatch = crewPair;
    supervisionFile = supervisionPair;
  };

  # Every directory under home/.agents/skills is one skill or a bundle of skills,
  # so the skill links are generated and a new skill needs no edit here. Both
  # roots are linked because pi and Copilot scan ~/.agents/skills while Claude
  # Code scans ~/.claude/skills.
  #
  # A skill that belongs to one machine only goes in home/.agents/skills-<host>,
  # which is linked on that host and nowhere else. The host comes from the
  # configuration name in flake.nix, not from the environment, so CI evaluating
  # both hosts still checks both directories.
  skillRoots = [
    ".agents"
    ".claude"
  ];
  skillDirs = [
    "home/.agents/skills"
    "home/.agents/skills-${hostName}"
  ];
  # One entry per (root, skill) pair, before listToAttrs collapses them.
  skillNamesByDir = map (
    dir:
    let
      entries = builtins.readDir (../.. + "/${dir}");
    in
    builtins.filter (name: entries.${name} == "directory") (builtins.attrNames entries)
  ) skillDirs;
  skillEntries = builtins.concatLists (
    builtins.genList (
      i:
      let
        dir = builtins.elemAt skillDirs i;
        names = builtins.elemAt skillNamesByDir i;
      in
      builtins.concatMap (
        name:
        map (root: {
          name = "${root}/skills/${name}";
          value = "${dir}/${name}";
        }) skillRoots
      ) names
    ) (builtins.length skillDirs)
  );
  skillLinks = builtins.listToAttrs skillEntries;

  # listToAttrs keeps the first of a duplicate name and drops the rest, so a
  # per-host skill that reuses a shared skill's name would silently never link.
  # Catch it here instead of shipping a skill that looks installed and is not.
  allSkillNames = builtins.concatLists skillNamesByDir;
  duplicateSkillNames = builtins.filter (
    name: builtins.length (builtins.filter (other: other == name) allSkillNames) > 1
  ) allSkillNames;

  # $HOME-relative link target -> repo-relative source. How each one reaches the
  # machine is crew.liveLinks' business, below.
  symlinks = {
    ".config/wezterm" = "home/.config/wezterm";
    ".config/nvim" = "home/.config/nvim";
    # Only config.toml: herdr writes its runtime state (sockets, logs, session
    # snapshots) into ~/.config/herdr, and linking the directory put all of it in
    # this repo. Same reason as ~/.pi/agent below.
    ".config/herdr/config.toml" = "home/.config/herdr/config.toml";
    # Claude reads CLAUDE.md; other agents read AGENTS.md - same file, one copy.
    ".claude/CLAUDE.md" = "home/AGENTS.md";
    ".claude/AGENTS.md" = "home/AGENTS.md";
    # Pi's agent directory. Only the two config files are linked, because pi writes
    # its own runtime state (auth.json, trust.json, sessions) into ~/.pi/agent.
    # settings.json is generated from personal.nix (see home.file below), so the
    # model lives in one file; AGENTS.md is the same global instructions file, read
    # here by pi.
    ".pi/agent/AGENTS.md" = "home/AGENTS.md";
  }
  // lib.optionalAttrs runsHost {
    # firstmate stays a manual clone at ~/firstmate (it updates itself); only its
    # local, gitignored dispatch config and supervision pins come from here, and
    # all three are generated from personal.nix so the models are declared once.
    # Shadows the harness so a crewmate pane, which starts without the key `mate`
    # injects, gets its role's key from the vault for its own lifetime; the
    # wrapper owns why. ~/.local/bin is first on PATH.
    ".local/bin/pi" = "home/.local/bin/pi";
    # The model-policy checker the wrapper shells out to, and the pi
    # extension that warns inside a session when its model leaves the
    # policy in ~/.config/agentic-dev-env/model-policy.json.
    ".local/bin/model-policy-check" = "home/.local/bin/model-policy-check";
    ".pi/agent/extensions/model-policy.ts" = "home/.pi/agent/extensions/model-policy.ts";
  }
  // skillLinks;

  # How one entry of that table reaches $HOME, which is the one thing the two
  # machines disagree about. crew.liveLinks names the posture per host, so the table
  # above stays one list and the laptop is the default:
  #
  #   live links (true)   the real file stays in the checkout and $HOME reaches it
  #                       through a store symlink, so an edit applies without a
  #                       rebuild. This is what the guides promise for the laptop.
  #   store copies (false)
  #                       the entry is a path, so home-manager copies it into the
  #                       read-only store. A process running as the operator can no
  #                       longer rewrite AGENTS.md, a skill, the pi wrapper or the
  #                       terminal config, which is the posture for a machine nobody
  #                       watches.
  #
  # Both branches keep the repo as the source of truth; only the edit path differs.
  homeFile =
    source:
    if crewLiveLinks then
      {
        source = config.lib.file.mkOutOfStoreSymlink "${agenticDevEnv}/${source}";
      }
    else
      {
        # A path in the flake's store copy of this repo. Home-manager links $HOME at
        # it, and the store is read-only, so the file cannot be edited in place.
        source = ../.. + "/${source}";
      };

  # A live link never checks that its target exists, so a typo in the table above
  # would activate a dangling link and the config would silently be absent.
  missingSources = builtins.filter (target: !builtins.pathExists (../.. + "/${symlinks.${target}}")) (
    builtins.attrNames symlinks
  );
in
assert lib.assertMsg (missingSources == [ ])
  "home.nix: these link targets do not exist in the repo: ${lib.concatStringsSep ", " missingSources}";
assert lib.assertMsg (duplicateSkillNames == [ ])
  "home.nix: these skills are defined in more than one skill directory: ${lib.concatStringsSep ", " duplicateSkillNames}";
{
  imports = [
    (import ../pilot.nix { enabled = runsHost && pilotEnabled; })
  ];

  home = {
    inherit (identity) username homeDirectory;
    stateVersion = "24.11";
    packages =
      with pkgs;
      [
        # cli use i constantly
        ripgrep # fast search
        fd # fast find
        fzf # fuzzy finder
        jq # json on command line
        lazygit
        neovim
        # Swift linting and formatting for the Swift projects. Both are standalone
        # binaries, so no Xcode toolchain comes with them. Run them in strict mode:
        # swiftlint lint --strict, swift-format lint --strict.
        swiftlint
        swift-format
        # the font everything renders in
        nerd-fonts.hack
      ]
      # formatters and linters the checks shell out to, defined once in tools.nix
      ++ (import ../../tools.nix { inherit pkgs; })
      # The crew's CLIs and the single Node runtime they are wrapped with, so no
      # tool here floats on an npm global or a curl | sh installer.
      ++ builtins.attrValues crewTools
      ++ [ nodejs_24 ]
      # The agent harness. It comes from the pi flake input rather than nixpkgs
      # because the flake pins the release and ships the Node runtime with it.
      ++ [ piPackage ];
    # firstmate's treehouse and no-mistakes installers put their binaries here
    # (they fall back to a sudo write of /usr/local/bin when this is not on PATH).
    # PATH itself is exported in programs.zsh initContent: .zshenv is wiped by
    # path_helper in a login shell.
    sessionVariables.EDITOR = "nvim";
    # The link table above, delivered as live links or store copies (see homeFile).
    file =
      builtins.mapAttrs (_: homeFile) symlinks
      // {
        # Apple's CommandLineTools gitconfig installs an ambient osxkeychain helper, so any
        # process running as me can ask `git credential fill` for a GitHub token. An empty
        # helper resets the inherited list; GitHub auth for this machine is SSH.
        ".config/git/config".text = ''
          [credential]
              helper =
        '';
      }
      // builtins.mapAttrs (_: value: { text = builtins.toJSON value; }) modelFiles
      // builtins.mapAttrs (_: text: { inherit text; }) supervisionFiles
      // {
        # The pi wrapper reads each role's secret name from here, so the names
        # live in personal.nix and not in a tracked script. The wrapper picks
        # between them by launch shape: a dispatched crewmate launch carries
        # --model and gets the crew key; any other launch defaults to the first
        # mate's model (settings.json) and gets the first mate key.
        ".config/agentic-dev-env/firstmate-model-key-secret".text = personal.firstmateModel.keySecret;
        ".config/agentic-dev-env/crew-model-key-secret".text = personal.crewModel.keySecret;
        # The split model policy (see modelPolicy above): who may run which
        # provider/model. Rendered, not linked, because it is personal
        # values as data, like the secret names beside it.
        ".config/agentic-dev-env/model-policy.json".text = builtins.toJSON modelPolicy;
      };

    # A generation that linked the whole ~/.config/herdr directory made the repo's
    # own config.toml the link target, so activating the file link above wrote a
    # store link over that file and closed a loop: ~/.config/herdr -> store -> repo
    # -> store -> ... herdr then failed every config read with "Too many levels of
    # symbolic links" and silently ran on defaults. Only a leftover directory
    # symlink is replaced, because ~/.config/herdr must stay a real directory that
    # herdr writes its sockets, logs and session snapshots into.
    activation.herdr-config-dir = lib.hm.dag.entryBefore [ "linkGeneration" ] ''
      if [[ -L "$HOME/.config/herdr" ]]; then
        run rm -f "$HOME/.config/herdr"
        run mkdir -p "$HOME/.config/herdr"
      fi
    '';
  };

  # no-mistakes runs a background daemon, and its curl | sh installer wrote a
  # plist pointing at ~/.no-mistakes/bin - a path a Nix bump cannot move. Owning
  # the agent here regenerates the plist with the store path; home-manager
  # re-bootstraps an agent whose plist changed, so a bump restarts the daemon on
  # the new binary. The attribute name has to equal Label: home-manager boots the
  # agent out by plist filename.
  launchd.agents = lib.optionalAttrs runsHost {
    "com.kunchenguid.no-mistakes.daemon" = {
      enable = true;
      config = {
        Label = "com.kunchenguid.no-mistakes.daemon";
        ProgramArguments = [
          "${crewTools.no-mistakes}/bin/no-mistakes"
          "daemon"
          "run"
          "--root"
          "${config.home.homeDirectory}/.no-mistakes"
        ];
        WorkingDirectory = "${config.home.homeDirectory}/.no-mistakes";
        # launchd hands an agent a bare PATH. The daemon shells out to git, gh and
        # pi, and pi's wrapper lives in ~/.local/bin.
        EnvironmentVariables = {
          HOME = config.home.homeDirectory;
          PATH = lib.concatStringsSep ":" [
            "${config.home.homeDirectory}/.local/bin"
            "${config.home.profileDirectory}/bin"
            "/opt/homebrew/bin"
            "/opt/homebrew/sbin"
            "/usr/local/bin"
            "/usr/bin"
            "/bin"
            "/usr/sbin"
            "/sbin"
          ];
        };
        StandardOutPath = "${config.home.homeDirectory}/.no-mistakes/logs/daemon-launchd.log";
        StandardErrorPath = "${config.home.homeDirectory}/.no-mistakes/logs/daemon-launchd.log";
        RunAtLoad = true;
        KeepAlive = true;
      };
    };
  };

  programs = {
    zsh = {
      enable = true;
      autosuggestion.enable = true; # ghost text from history
      syntaxHighlighting.enable = true; # commands turn green when valid
      # /etc/zprofile rebuilds PATH with path_helper after .zshenv, so a login shell
      # would drop a .zshenv export. .zshrc runs later, which keeps this one.
      # typeset -U stops a nested shell from appending a second copy of the entry.
      initContent = ''
        typeset -U path
        path=("$HOME/.local/bin" $path)
        bindkey '^f' autosuggest-accept
      '';
      shellAliases = {
        ".." = "cd ..";
        add = "git add .";
        push = "git push";
        pull = "git pull";
        m = "git switch main";
      }
      // lib.optionalAttrs runsHost {
        # The first mate: pi in ~/firstmate, spawning crewmates into herdr. The model
        # is not named here on purpose: pi reads it from ~/.pi/agent/settings.json,
        # which is generated from personal.firstmateModel, so swapping it is one
        # edit there and a rebuild. The first mate's key rides along for the mate
        # itself only; crewmate panes come from a herdr server that never saw it,
        # so the pi wrapper in ~/.local/bin injects the crew key per crewmate.
        mate = "(cd ~/firstmate && av inject +${personal.firstmateModel.keySecret} -- env FM_BACKEND=herdr pi)";
      };
    };

    starship = {
      enable = true;
      settings = {
        add_newline = false;
        format = "$directory$git_branch$git_status$cmd_duration$line_break$character";
        character = {
          success_symbol = "[❯](purple)";
          error_symbol = "[❯](red)";
        };
        cmd_duration.format = "[$duration]($style) ";
      };
    };

    # Apple stores the SSH key passphrase once and hands it back here, so git over SSH
    # works without retyping it (`av scan`: openssh wants the key encrypted at rest).
    ssh = {
      enable = true;
      enableDefaultConfig = false;
      settings."*" = {
        AddKeysToAgent = "yes";
        UseKeychain = "yes";
        IdentityFile = "~/.ssh/id_ed25519";
      };
    };
  };

  fonts.fontconfig.enable = true;
}
