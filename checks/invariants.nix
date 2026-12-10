# The invariants the flake asserts, as a table of rows.
#
# One row is one assertion with its own message, so a failure names the clause that
# broke instead of collapsing a whole group into one boolean. `checks/default.nix`
# turns each row into its own derivation and each group into a check of the group's
# own name, which is the name docs and ADRs cite.
#
# Rows read the settled values, not the inputs: the guest's rendered JSON and the
# flags launchd would actually be given.
{
  lib,
  guestHome,
  guestHost,
  guestPersonal,
  primary,
  mini,
}:
let
  row =
    group: clause: expectation:
    expectation
    // {
      inherit group clause;
    };

  # A comparison row. The message names the value that drifted and both sides, so a
  # failure says what to change rather than only that something is wrong.
  expectEq = what: expected: actual: {
    ok = actual == expected;
    msg = "${what} is ${builtins.toJSON actual}, expected ${builtins.toJSON expected}.";
  };

  hasFlag =
    args: flag: value:
    lib.hasInfix "--${flag} ${value}" (lib.concatStringsSep " " args);

  # The value that follows a flag in a settled argument list, or null when the flag
  # is absent. `hasFlag` cannot serve here: the broker's allowlist is a store path,
  # so the value nobody can name in advance is the one worth asserting.
  flagValue =
    args: flag:
    let
      index = lib.lists.findFirstIndex (arg: arg == "--${flag}") null args;
    in
    if index == null then null else builtins.elemAt args (index + 1);

  # --- crew-sandbox-model-wiring ------------------------------------------------
  #
  # The host services and the guest must name the same provider. They are two
  # separate configurations, so nothing but these rows stops them drifting apart.
  #
  # Read the guest's rendered pi files defensively: if the override is gone the
  # module ships `source` instead of `text`, and home-manager leaves `text` null. A
  # missing attribute here would surface as an opaque evaluation error rather than
  # the row's own message.
  guestFileText =
    name:
    let
      text = guestHome.config.home.file.${name}.text or null;
    in
    if builtins.isString text then text else "";
  guestModels =
    let
      text = guestFileText ".pi/agent/models.json";
    in
    if text == "" then { } else builtins.fromJSON text;
  guestSettings =
    let
      text = guestFileText ".pi/agent/settings.json";
    in
    if text == "" then { } else builtins.fromJSON text;
  # A missing provider is the drift these rows exist to catch. Defaulting to an
  # empty set makes the comparisons below false, so each fails with its own message
  # instead of an "attribute does not exist" evaluation error.
  guestProvider = guestModels.providers.${guestPersonal.model.provider} or { };

  # The gateway nix/guest-pi.nix builds. It is spelled out rather than imported so
  # this row catches a guest file that moved off it.
  gatewayUrl = "http://host.lima.internal:3130/model";

  # The guest is built from one host's merged values, so the services it must
  # agree with are that host's. Comparing it against a different host would read a
  # legitimate per-host overlay difference as drift.
  proxyArgs = hosts.${guestHost}.config.services.crew-sandbox._proxyArgs;
  brokerArgs = hosts.${guestHost}.config.services.crew-sandbox._brokerArgs;

  # The broker's repository policy comes from personal.nix, never from the example
  # compiled into the binary: that example names `crew-broker`, a repository the
  # operator does not have, so a real project's token request is refused by a policy
  # nobody chose.
  exampleBrokerRepos = [ "crew-broker" ];
  brokerRepos = guestPersonal.githubApp.repos or [ ];
  brokerReposAllow = flagValue brokerArgs "repos-allow";
  brokerInstallation = flagValue brokerArgs "installation";
  brokerInstallationId = guestPersonal.githubApp.installationId or "";
  # A GitHub repository is an `owner/name` pair and the broker compares it exactly,
  # so a bare name or a leftover `<owner>/<repo>` placeholder can never match.
  brokerRepoShaped = repo: builtins.match "[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+" repo != null;
  # personal.nix is gitignored, so CI and a fresh clone evaluate the loader's generic
  # defaults, where the App id is still a placeholder. The wiring rows hold either
  # way; the ones about the operator's own policy bind only once the App id is real.
  brokerConfigured = !(builtins.elem "githubApp.id" guestPersonal._placeholders);

  # The guest's toolchain gate asserts each of these resolves under /nix/store, so a
  # tool that arrives from the distribution fails rather than passing quietly.
  guestTools = [
    "pi"
    "git"
    "gh"
    "herdr"
  ];
  guestToolNames = map (p: p.name) guestHome.config.home.packages;
  hasGuestTool = name: builtins.any (n: lib.hasPrefix "${name}-" n) guestToolNames;
  # `check toolchain --expected-tools "pi git gh herdr"` must be able to pass.
  guestToolRow =
    tool:
    row "crew-sandbox-model-wiring" "guest-tool-${tool}" {
      ok = hasGuestTool tool;
      msg = "the guest's home packages have no ${tool}, so check toolchain cannot resolve it under /nix/store inside the VM.";
    };

  # --- crew-targets -------------------------------------------------------------
  #
  # Every target is evaluated, not just the ones this machine runs. A host file that
  # names a target whose modules no longer evaluate should fail here rather than on
  # the machine it names.
  #
  # The placement is pinned rather than derived from the modules, because it is the
  # decision docs/host-split-plan.md records; a host file silently losing a target
  # is exactly the drift this catches.
  hosts = {
    inherit primary mini;
  };
  targetsOf = host: hosts.${host}.config.crew.targets;
  expectedTargets = {
    # The laptop: the crew runs in the operator's own account.
    primary = [ "host" ];
    # The mini: the host crew uses the operator's account; the guest supplies the
    # isolation boundary.
    mini = [
      "host"
      "vm"
    ];
  };
  allTargets = lib.unique (lib.concatMap targetsOf (builtins.attrNames hosts));
  knownTargets = [
    "host"
    "vm"
  ];
  placementRow =
    host:
    row "crew-targets" "placement-${host}" (
      expectEq "the ${host} host's crew.targets" expectedTargets.${host} (targetsOf host)
    );

  # --- homebrew-state-owner -----------------------------------------------------
  #
  # The mini's Homebrew activation must restore `var/homebrew` ownership before the
  # bundle runs, or a tap the operator owns stops being writable. Only the
  # activation text can say whether it still does. See ADR-0015.
  miniHomebrewSetup = mini.config.system.activationScripts.setup-homebrew.text;
  miniHomebrewUser = mini.config.homebrew.user;
  miniHomebrewStateDir = mini.config.homebrew.prefix + "/var/homebrew";
in
[
  # The guest reaches the model only through the host gateway: its provider is
  # OpenAI-compatible, points at the gateway, and authenticates with its own token.
  (row "crew-sandbox-model-wiring" "guest-api" (
    expectEq "the guest provider's api" "openai-completions" (guestProvider.api or null)
  ))
  (row "crew-sandbox-model-wiring" "guest-base-url" (
    expectEq "the guest provider's baseUrl" gatewayUrl (guestProvider.baseUrl or null)
  ))
  (row "crew-sandbox-model-wiring" "guest-api-key" (
    expectEq "the guest provider's apiKey" "!cat /etc/crew-model-token" (guestProvider.apiKey or null)
  ))
  (row "crew-sandbox-model-wiring" "guest-default-provider" (
    expectEq "the guest's defaultProvider" guestPersonal.model.provider (
      guestSettings.defaultProvider or null
    )
  ))
  (row "crew-sandbox-model-wiring" "guest-default-model" (
    expectEq "the guest's defaultModel" guestPersonal.model.name (guestSettings.defaultModel or null)
  ))
  (row "crew-sandbox-model-wiring" "guest-default-thinking-level" (
    expectEq "the guest's defaultThinkingLevel" guestPersonal.model.thinkingLevel (
      guestSettings.defaultThinkingLevel or null
    )
  ))

  # The flags the launchd services are actually given, not the options they read.
  (row "crew-sandbox-model-wiring" "proxy-model-upstream" {
    ok = hasFlag proxyArgs "model-upstream" guestPersonal.model.upstream;
    msg = "the proxy arguments do not carry --model-upstream ${guestPersonal.model.upstream}: ${builtins.toJSON proxyArgs}";
  })
  (row "crew-sandbox-model-wiring" "proxy-model-key-env" {
    ok = hasFlag proxyArgs "model-key-env" guestPersonal.model.keySecret;
    msg = "the proxy arguments do not carry --model-key-env ${guestPersonal.model.keySecret}: ${builtins.toJSON proxyArgs}";
  })
  (row "crew-sandbox-model-wiring" "broker-app-id" {
    ok = hasFlag brokerArgs "app-id" guestPersonal.githubApp.id;
    msg = "the broker arguments do not carry --app-id ${guestPersonal.githubApp.id}: ${builtins.toJSON brokerArgs}";
  })

  # The broker's policy comes from personal.nix too. `--repos-allow` must be passed
  # at all, or the broker falls back to the embedded example, and the installation
  # the tokens are minted for must be the operator's.
  (row "crew-sandbox-model-wiring" "broker-repos-allow" {
    ok = brokerReposAllow != null;
    msg = "the broker arguments do not carry --repos-allow, so the broker falls back to the embedded example allowlist: ${builtins.toJSON brokerArgs}";
  })
  (row "crew-sandbox-model-wiring" "broker-installation" {
    ok = brokerInstallation == brokerInstallationId;
    msg = "the broker's --installation is ${builtins.toJSON brokerInstallation}, expected personal.nix's githubApp.installationId ${builtins.toJSON brokerInstallationId}.";
  })
  (row "crew-sandbox-model-wiring" "broker-repos-set" {
    ok = !brokerConfigured || (brokerRepos != [ ] && brokerRepos != exampleBrokerRepos);
    msg = "githubApp.id is set, but githubApp.repos is empty or still the example's ${builtins.toJSON exampleBrokerRepos}: ${builtins.toJSON brokerRepos}. List each repository the broker may mint for as \"owner/name\".";
  })
  (row "crew-sandbox-model-wiring" "broker-repos-shaped" {
    ok = !brokerConfigured || builtins.all brokerRepoShaped brokerRepos;
    msg = "githubApp.repos has an entry that is not owner/name: ${builtins.toJSON brokerRepos}";
  })

  # `check toolchain --expected-tools` must find every tool, so a tool that arrives
  # from the distribution instead of /nix/store fails here.
]
++ map guestToolRow guestTools
++ [
  # The guest's home is one output, so it is built from this host's merged values;
  # that host has to be one that actually runs the guest.
  (row "crew-targets" "guest-host-runs-vm" {
    ok = builtins.elem "vm" (targetsOf guestHost);
    msg = "the guest is built from ${guestHost}'s merged personal values, but that host does not run the vm target: ${builtins.toJSON (targetsOf guestHost)}.";
  })
  (row "crew-targets" "known-targets" {
    ok = builtins.all (t: builtins.elem t knownTargets) allTargets;
    msg = "a host names a target the option does not know about: ${builtins.toJSON allTargets}, known: ${builtins.toJSON knownTargets}.";
  })
]
++ map placementRow (builtins.attrNames expectedTargets)
++ [
  (row "crew-targets" "guest-home-evaluates" {
    # The guest's home config is what the `vm` target runs, so it must evaluate
    # whenever any host claims that target.
    ok =
      !(builtins.elem "vm" allTargets)
      || (guestHome.config.home.activationPackage.drvPath or null) != null;
    msg = "a host claims the vm target, but the guest's home configuration does not evaluate.";
  })

  (row "homebrew-state-owner" "chown-user" {
    ok = lib.hasInfix ("/usr/sbin/chown -R " + lib.escapeShellArg miniHomebrewUser) miniHomebrewSetup;
    msg = "the mini's Homebrew activation text no longer runs /usr/sbin/chown -R ${miniHomebrewUser}.";
  })
  (row "homebrew-state-owner" "state-dir" {
    ok = lib.hasInfix (lib.escapeShellArg miniHomebrewStateDir) miniHomebrewSetup;
    msg = "the mini's Homebrew activation text no longer covers ${miniHomebrewStateDir}.";
  })
]
