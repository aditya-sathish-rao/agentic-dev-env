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
  primaryPersonal,
  mini,
  template,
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
  guestProvider = guestModels.providers.${guestPersonal.crewModel.provider} or { };

  # The gateway modules/guest/guest-pi.nix builds. It is spelled out rather than
  # imported so this row catches a guest file that moved off it.
  gatewayUrl = "http://host.lima.internal:3130/model";

  # --- firstmate-crew-model-split ---------------------------------------------
  #
  # The first mate and the crew run different models from different personal
  # blocks. These rows read the host's rendered files back against the primary
  # host's personal values and the guest's against the guest host's, so a
  # module that reaches for the wrong block fails with the file that drifted
  # rather than with a crewmate signed out weeks later.
  hostFileText =
    name:
    let
      files = primary.config.home-manager.users.${primary.config.system.primaryUser}.home.file;
      text = files.${name}.text or null;
    in
    if builtins.isString text then text else "";
  parseJsonFile = text: if text == "" then { } else builtins.fromJSON text;
  hostSettings = parseJsonFile (hostFileText ".pi/agent/settings.json");
  hostDispatch = parseJsonFile (hostFileText "firstmate/config/crew-dispatch.json");
  hostDispatchProfile =
    let
      profile = builtins.head (hostDispatch.default or [ { } ]);
    in
    if builtins.isAttrs profile then profile else { };
  guestDispatch = parseJsonFile (guestFileText "firstmate/config/crew-dispatch.json");
  guestDispatchProfile =
    let
      profile = builtins.head (guestDispatch.default or [ { } ]);
    in
    if builtins.isAttrs profile then profile else { };
  mateAlias =
    primary.config.home-manager.users.${primary.config.system.primaryUser}.programs.zsh.shellAliases.mate
      or "";

  # --- model-policy -----------------------------------------------------------
  #
  # The runtime policy file the wrapper, checker and extension judge against.
  # These rows read the rendered JSON back against the personal blocks it is
  # generated from, so a module reaching for the wrong block fails here with
  # the file that drifted instead of warning (or not warning) at runtime. The
  # supervision model id is compared stripped of a redundant provider prefix,
  # mirroring modules/home/home.nix.
  hostHomeFiles = primary.config.home-manager.users.${primary.config.system.primaryUser}.home.file;
  guestHomeFiles = guestHome.config.home.file;
  hostPolicy = parseJsonFile (hostFileText ".config/agentic-dev-env/model-policy.json");
  guestPolicy = parseJsonFile (guestFileText ".config/agentic-dev-env/model-policy.json");
  supervisionPrefix = "${primaryPersonal.firstmateModel.supervision.provider}/";
  supervisionModelName =
    if lib.hasPrefix supervisionPrefix primaryPersonal.firstmateModel.supervision.name then
      builtins.substring (builtins.stringLength supervisionPrefix)
        (builtins.stringLength primaryPersonal.firstmateModel.supervision.name)
        primaryPersonal.firstmateModel.supervision.name
    else
      primaryPersonal.firstmateModel.supervision.name;
  pairOf = p: m: {
    provider = p;
    model = m;
  };

  # The guest is built from one host's merged values, so the services it must
  # agree with are that host's. Comparing it against a different host would read a
  # legitimate per-host overlay difference as drift.
  proxyArgs = hosts.${guestHost}.config.services.crew-sandbox._proxyArgs;
  brokerArgs = hosts.${guestHost}.config.services.crew-sandbox._brokerArgs;

  # The mini's services start through the Automic Vault Launcher Bundle shim
  # (modules/darwin/crew-sandbox.nix); the primary runs the store binary.
  miniPackage = mini.config.services.crew-sandbox.package;
  primaryPackage = primary.config.services.crew-sandbox.package;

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

  # --- crew-sandbox-egress-allow ------------------------------------------------
  #
  # The proxy's allowlist is this repository's declared file, one host and one reason
  # per line, never the example compiled into the pinned binary. These rows read the
  # file a person edits and the flag launchd is actually given, so an entry added
  # without a reason, or a service that stops passing the file, fails here.
  egressAllowSource = ../modules/darwin/egress-allow;
  egressAllowText = builtins.readFile egressAllowSource;
  egressAllowPath = flagValue proxyArgs "egress-allow";
  # A line is blank, a whole-line comment, or `<host> # <reason>`. The proxy strips
  # the `#` and everything after it, so the host is the part before the first one.
  egressAllowLines = builtins.filter (line: line != "" && !(lib.hasPrefix "#" line)) (
    map lib.trim (lib.splitString "\n" egressAllowText)
  );
  egressAllowHost = line: lib.trim (lib.head (lib.splitString "#" line));
  egressAllowReason = line: lib.trim (lib.concatStringsSep "#" (lib.tail (lib.splitString "#" line)));
  # One DNS name and nothing broader: no leading dot (which would admit every
  # subdomain), no `*`, no bare TLD (the pattern needs at least two labels), and no
  # address, because only names are allowed and the proxy resolves them itself.
  egressAllowHostShaped =
    host:
    builtins.match "[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+" host != null;
  egressAllowHosts = map egressAllowHost egressAllowLines;
  egressAllowBadHosts = builtins.filter (host: !(egressAllowHostShaped host)) egressAllowHosts;
  egressAllowReasonShaped =
    reason: lib.hasPrefix "evidence:" reason || lib.hasPrefix "provisional:" reason;
  egressAllowBadReasons = builtins.filter (
    line: !(egressAllowReasonShaped (egressAllowReason line))
  ) egressAllowLines;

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

  # --- add-a-machine-template ---------------------------------------------------
  #
  # hosts/_template/default.nix is what a third machine is copied from, so it is
  # evaluated here rather than only read: a template nobody evaluates rots
  # silently, and the person who finds out is the one copying it. The host name it
  # is built under is flake.nix's business; these rows read the result.
  templateDrvPath = template.config.system.build.toplevel.drvPath;
  templateText = builtins.readFile ../hosts/_template/default.nix;
  # A template that carries a personal value copies it onto every machine made
  # from it, into a public repository. These are the three kinds it must never
  # name: a repository, a hostname, and a secret. The value belongs in
  # personal.nix, or in that machine's own personal.<host>.nix overlay.
  templateForbidden = [
    {
      clause = "no-repository";
      needle = "github.com";
      what = "a repository";
    }
    {
      clause = "no-hostname";
      needle = "networking.hostName";
      what = "a hostname";
    }
    {
      clause = "no-secret";
      needle = "keySecret";
      what = "a vault secret";
    }
  ];
  templateTextRow =
    forbid:
    row "add-a-machine-template" forbid.clause {
      ok = !(lib.hasInfix forbid.needle templateText);
      msg = "hosts/_template/default.nix names ${forbid.what} (${forbid.needle}), so every machine copied from it would carry that value; keep it in personal.nix or personal.<host>.nix.";
    };

  # --- homebrew-state-owner -----------------------------------------------------
  #
  # The mini's Homebrew activation must restore `var/homebrew` ownership before the
  # bundle runs, or a tap the operator owns stops being writable. Only the
  # activation text can say whether it still does. See ADR-0015.
  miniHomebrewSetup = mini.config.system.activationScripts.setup-homebrew.text;
  miniHomebrewUser = mini.config.homebrew.user;
  miniHomebrewStateDir = mini.config.homebrew.prefix + "/var/homebrew";

  # --- home-links ---------------------------------------------------------------
  #
  # crew.liveLinks is the one thing the two machines disagree about, and the guides
  # promise a different posture per machine (docs/guides/day-to-day.md). The option
  # decides the *shape* each entry of the link table settles to: a live link is a
  # derivation, a store symlink back into the checkout, and a store copy is the plain
  # path home-manager copies into the read-only store.
  #
  # tests/home-links.test.sh proves the same promise by building the entries and
  # reading the store back, which needs a Darwin builder. These rows assert the switch
  # on the settled value, so a gate that cannot build for Darwin still fails when the
  # option stops reaching the link table; the materialization itself is the part that
  # gate cannot see, and ADR-0019 records it.
  hostConfigs = {
    inherit primary mini;
  };
  # One target per delivery shape the guides name. The table itself is home.nix's.
  promisedHomeFiles = [
    ".claude/CLAUDE.md"
    ".config/wezterm"
    ".local/bin/pi"
    ".agents/skills/writing-for-agents"
  ];
  homeLinkShape =
    source:
    if source == null then
      "absent"
    else if builtins.isPath source then
      "store-copy"
    else if builtins.isAttrs source && source ? outPath then
      "derivation"
    else
      "something else";
  # The posture each machine is documented to have. The same promise is stated in
  # docs/guides/day-to-day.md and read back from the store by
  # tests/home-links.test.sh; a machine that really changes posture changes all
  # three.
  documentedLiveLinks = {
    primary = true;
    mini = false;
  };
  homeLinkRows =
    host:
    let
      config = hostConfigs.${host};
      live = config.config.crew.liveLinks;
      files = config.config.home-manager.users.${config.config.system.primaryUser}.home.file;
      shapeOf = target: homeLinkShape (files.${target}.source or null);
      expected = if live then "derivation" else "store-copy";
      drifted = builtins.filter (target: shapeOf target != expected) promisedHomeFiles;
    in
    [
      (row "home-links" "${host}-documented-posture" {
        ok = live == documentedLiveLinks.${host};
        msg = "${host} has crew.liveLinks=${builtins.toJSON live}, but it is documented as the ${
          if documentedLiveLinks.${host} then "live" else "copy"
        } posture. docs/guides/day-to-day.md promises it and tests/home-links.test.sh proves it; change them with the host file if the machine really changes.";
      })
      (row "home-links" "${host}-entry-shape" {
        ok = drifted == [ ];
        msg = "${host} has crew.liveLinks=${builtins.toJSON live}, so every link-table entry should settle to a ${expected}, and these do not: ${
          builtins.toJSON (map (target: "${target} (${shapeOf target})") drifted)
        }. A live link is a derivation, a store symlink back into the checkout; a store copy is a plain path.";
      })
    ];

  # --- option-descriptions ------------------------------------------------------
  #
  # No option ships without a description: it is the only thing a reader of the
  # generated manual, or of the evaluated option tree, can see, and an option
  # nobody explained is a trap.
  #
  # Two enumerations, so neither can be survived by adding a file:
  #
  #   1. Evaluation. Every option the three configurations actually build is read
  #      from the merged option tree, and each option declared by a file under this
  #      repo must carry a non-empty description. Options that input flakes
  #      (nix-darwin, home-manager, crew-sandbox) declare are skipped: they are not
  #      this repo's to describe.
  #   2. The tree walk. Every `.nix` file in this repo except this `checks/`
  #      directory is read, and a file whose text names `mkOption` or
  #      `mkEnableOption` must appear in some evaluated option's declarations.
  #      That is what makes a new module file impossible to miss: a file nobody
  #      imports fails its own row instead of quietly never being checked.
  #
  # The description is read from the merged option, not from each declaration: a
  # description set for an option describes that option, whichever of its
  # declaring files sets it.
  sourceRoot = toString ../.;
  # The check machinery is not configuration: its own source names `mkOption` in
  # the scan below, and it declares no option for anyone to edit.
  unscannedDirs = [
    "checks"
    ".git"
    ".direnv"
    "result"
  ];
  nixFilesIn =
    dir: relative:
    let
      entries = builtins.readDir dir;
    in
    lib.concatMap (
      name:
      let
        kind = entries.${name};
      in
      if kind == "directory" then
        (
          if builtins.elem name unscannedDirs then
            [ ]
          else
            nixFilesIn (dir + "/${name}") (relative ++ [ name ])
        )
      else if kind == "regular" && lib.hasSuffix ".nix" name then
        let
          text = builtins.readFile (dir + "/${name}");
        in
        [
          {
            file = lib.concatStringsSep "/" (relative ++ [ name ]);
            declaresOptions = lib.hasInfix "mkOption" text || lib.hasInfix "mkEnableOption" text;
          }
        ]
      else
        [ ]
    ) (builtins.attrNames entries);
  optionDeclaringFiles = map (file: file.file) (
    builtins.filter (file: file.declaresOptions) (nixFilesIn ../. [ ])
  );

  # The options of one configuration, flattened. A submodule's own options live
  # under its type, not under the outer option, so they are walked too: through a
  # submodule's modules, and through a container (`attrsOf`, `listOf`, ...) to the
  # type it holds. Some types nest themselves (`types.anything` recurses), so the
  # walk is depth-limited; option trees a person writes are far shallower.
  containerTypes = [
    "attrsOf"
    "lazyAttrsOf"
    "listOf"
    "nonEmptyListOf"
    "nullOr"
    "either"
  ];
  nestedOptionsOf =
    depth: prefix: type:
    if depth <= 0 || !(builtins.isAttrs type) then
      [ ]
    else if (type.name or "") == "submodule" then
      optionsOf (depth - 1) prefix (type.getSubOptions prefix)
    else if
      builtins.elem (type.name or "") containerTypes && builtins.isAttrs (type.nestedTypes or null)
    then
      lib.concatMap (nestedOptionsOf (depth - 1) prefix) (builtins.attrValues type.nestedTypes)
    else
      [ ];
  optionsOf =
    depth: prefix: attrs:
    lib.concatMap (
      name:
      let
        value = attrs.${name};
      in
      if !(builtins.isAttrs value) || name == "_module" then
        [ ]
      else if (value._type or "") == "option" then
        [
          {
            path = lib.concatStringsSep "." (prefix ++ [ name ]);
            declarations = value.declarations or [ ];
            hasDescription = builtins.isString (value.description or null) && value.description != "";
          }
        ]
        ++ nestedOptionsOf depth (prefix ++ [ name ]) (value.type or null)
      else
        optionsOf depth (prefix ++ [ name ]) value
    ) (builtins.attrNames attrs);
  allOptions = lib.concatMap (config: optionsOf 5 [ ] config.options) [
    primary
    mini
    guestHome
  ];
  # An option can be declared in a file that another host imports too, so it
  # appears once per evaluated configuration. It is the same option: keep one row.
  localOptions = lib.attrValues (
    lib.listToAttrs (
      map
        (option: lib.nameValuePair "${option.path}|${lib.concatStringsSep "," option.localFiles}" option)
        (
          builtins.filter (option: option.localFiles != [ ]) (
            map (
              option:
              option
              // {
                localFiles = lib.unique (
                  builtins.concatMap (
                    declaration:
                    let
                      prefix = sourceRoot + "/";
                    in
                    if lib.hasPrefix prefix declaration then [ (lib.removePrefix prefix declaration) ] else [ ]
                  ) option.declarations
                );
              }
            ) allOptions
          )
        )
    )
  );
  coveredFiles = lib.unique (builtins.concatMap (option: option.localFiles) localOptions);
  # A declaration position can name a module file (crew-targets.nix) or the
  # directory that holds its default.nix, so compare without the extension and
  # let a covered directory cover the files below it.
  isCovered =
    file:
    let
      normalize = lib.removeSuffix ".nix";
    in
    builtins.any (
      covered: normalize covered == normalize file || lib.hasPrefix (normalize covered + "/") file
    ) coveredFiles;
  uncoveredFiles = builtins.filter (file: !(isCovered file)) optionDeclaringFiles;
  # A clause becomes a derivative name and is reached as `.#checks.<system>.<name>`,
  # where a dot would be read as another attribute in the path. Flatten both the
  # dots of an option path and the slashes of a file path before sanitizing.
  clauseName = text: lib.strings.sanitizeDerivationName (lib.replaceStrings [ "." ] [ "-" ] text);
  optionDescriptionRow =
    option:
    row "option-descriptions" (clauseName option.path) {
      ok = option.hasDescription;
      msg = "the option `${option.path}` declared in ${lib.concatStringsSep ", " option.localFiles} has no description; add one to its mkOption.";
    };
  uncoveredFileRow =
    file:
    row "option-descriptions" ("unimported-" + clauseName (lib.removeSuffix ".nix" file)) {
      ok = false;
      msg = "${file} names an option but no evaluated configuration imports it, so its option descriptions would never be checked; import it from a host or delete it.";
    };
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
    expectEq "the guest's defaultProvider" guestPersonal.crewModel.provider (
      guestSettings.defaultProvider or null
    )
  ))
  (row "crew-sandbox-model-wiring" "guest-default-model" (
    expectEq "the guest's defaultModel" guestPersonal.crewModel.name (
      guestSettings.defaultModel or null
    )
  ))
  (row "crew-sandbox-model-wiring" "guest-default-thinking-level" (
    expectEq "the guest's defaultThinkingLevel" guestPersonal.crewModel.thinkingLevel (
      guestSettings.defaultThinkingLevel or null
    )
  ))

  # The flags the launchd services are actually given, not the options they read.
  (row "crew-sandbox-model-wiring" "proxy-model-upstream" {
    ok = hasFlag proxyArgs "model-upstream" guestPersonal.crewModel.upstream;
    msg = "the proxy arguments do not carry --model-upstream ${guestPersonal.crewModel.upstream}: ${builtins.toJSON proxyArgs}";
  })
  (row "crew-sandbox-model-wiring" "proxy-model-key-env" {
    ok = hasFlag proxyArgs "model-key-env" guestPersonal.crewModel.keySecret;
    msg = "the proxy arguments do not carry --model-key-env ${guestPersonal.crewModel.keySecret}: ${builtins.toJSON proxyArgs}";
  })
  # The host split: settings and supervision follow the first mate's model,
  # dispatch names the crew model explicitly, and each key file carries its
  # own role's secret name.
  (row "firstmate-crew-model-split" "host-settings-provider" (
    expectEq "the host's defaultProvider" primaryPersonal.firstmateModel.provider (
      hostSettings.defaultProvider or null
    )
  ))
  (row "firstmate-crew-model-split" "host-settings-model" (
    expectEq "the host's defaultModel" primaryPersonal.firstmateModel.name (
      hostSettings.defaultModel or null
    )
  ))
  (row "firstmate-crew-model-split" "host-settings-thinking-level" (
    expectEq "the host's defaultThinkingLevel" primaryPersonal.firstmateModel.thinkingLevel (
      hostSettings.defaultThinkingLevel or null
    )
  ))
  (row "firstmate-crew-model-split" "host-dispatch-shared-quota" (
    expectEq "the host's crew-dispatch shared_quota" true (hostDispatch.shared_quota or null)
  ))
  (row "firstmate-crew-model-split" "host-dispatch-harness" (
    expectEq "the host's crew-dispatch harness" "pi" (hostDispatchProfile.harness or null)
  ))
  (row "firstmate-crew-model-split" "host-dispatch-provider" (
    expectEq "the host's crew-dispatch provider" primaryPersonal.crewModel.provider (
      hostDispatchProfile.provider or null
    )
  ))
  (row "firstmate-crew-model-split" "host-dispatch-effort" (
    expectEq "the host's crew-dispatch effort" (
      if primaryPersonal.pilot.enable or false then primaryPersonal.crewModel.thinkingLevel else null
    ) (hostDispatchProfile.effort or null)
  ))
  (row "firstmate-crew-model-split" "host-dispatch-model" (
    expectEq "the host's crew-dispatch model" primaryPersonal.crewModel.name (
      hostDispatchProfile.model or null
    )
  ))
  (row "firstmate-crew-model-split" "host-supervision-model" (
    expectEq "the host's supervision-branch-model"
      "${primaryPersonal.firstmateModel.supervision.provider}/${primaryPersonal.firstmateModel.supervision.name}"
      (hostFileText "firstmate/config/supervision-branch-model")
  ))
  (row "firstmate-crew-model-split" "host-supervision-effort" (
    expectEq "the host's supervision-branch-effort"
      primaryPersonal.firstmateModel.supervision.thinkingLevel
      (hostFileText "firstmate/config/supervision-branch-effort")
  ))
  (row "firstmate-crew-model-split" "host-mate-key" {
    ok =
      lib.hasInfix primaryPersonal.firstmateModel.keySecret mateAlias
      && (
        primaryPersonal.crewModel.keySecret == primaryPersonal.firstmateModel.keySecret
        || !(lib.hasInfix primaryPersonal.crewModel.keySecret mateAlias)
      );
    msg = "the mate alias is `${mateAlias}`, expected it to inject the first mate's key secret ${primaryPersonal.firstmateModel.keySecret} and no other role's key.";
  })
  (row "firstmate-crew-model-split" "host-firstmate-key-file" (
    expectEq "the firstmate-model-key-secret file" primaryPersonal.firstmateModel.keySecret (
      hostFileText ".config/agentic-dev-env/firstmate-model-key-secret"
    )
  ))
  (row "firstmate-crew-model-split" "host-crew-key-file" (
    expectEq "the crew-model-key-secret file" primaryPersonal.crewModel.keySecret (
      hostFileText ".config/agentic-dev-env/crew-model-key-secret"
    )
  ))
  # The guest split: dispatch and supervision both follow the crew model,
  # because the crew provider is the only one the guest's pi configures.
  (row "firstmate-crew-model-split" "guest-dispatch-provider" (
    expectEq "the guest's crew-dispatch provider" guestPersonal.crewModel.provider (
      guestDispatchProfile.provider or null
    )
  ))
  (row "firstmate-crew-model-split" "guest-dispatch-effort" (
    expectEq "the guest's crew-dispatch effort" (
      if guestPersonal.pilot.enable or false then guestPersonal.crewModel.thinkingLevel else null
    ) (guestDispatchProfile.effort or null)
  ))
  (row "firstmate-crew-model-split" "guest-dispatch-model" (
    expectEq "the guest's crew-dispatch model" guestPersonal.crewModel.name (
      guestDispatchProfile.model or null
    )
  ))
  (row "firstmate-crew-model-split" "guest-supervision-model" (
    expectEq "the guest's supervision-branch-model"
      "${guestPersonal.crewModel.provider}/${guestPersonal.crewModel.name}"
      (guestFileText "firstmate/config/supervision-branch-model")
  ))
  (row "firstmate-crew-model-split" "guest-supervision-effort" (
    expectEq "the guest's supervision-branch-effort" (
      if guestPersonal.pilot.enable or false then
        guestPersonal.firstmateModel.supervision.thinkingLevel
      else
        guestPersonal.crewModel.thinkingLevel
    ) (guestFileText "firstmate/config/supervision-branch-effort")
  ))
  (row "model-policy" "host-policy-firstmate" (
    expectEq "the host policy's firstmate pair"
      (pairOf primaryPersonal.firstmateModel.provider primaryPersonal.firstmateModel.name)
      (hostPolicy.firstmate or { })
  ))
  (row "model-policy" "host-policy-supervision" (
    expectEq "the host policy's supervision pair"
      (pairOf primaryPersonal.firstmateModel.supervision.provider supervisionModelName)
      (hostPolicy.supervision or { })
  ))
  (row "model-policy" "host-policy-crew" (
    expectEq "the host policy's crew pair"
      (pairOf primaryPersonal.crewModel.provider primaryPersonal.crewModel.name)
      (hostPolicy.crew or { })
  ))
  (row "model-policy" "host-policy-settings" (
    expectEq "the host policy's settings pair"
      (pairOf primaryPersonal.firstmateModel.provider primaryPersonal.firstmateModel.name)
      (hostPolicy.settings or { })
  ))
  (row "model-policy" "host-policy-dispatch" (
    expectEq "the host policy's dispatch pair"
      (pairOf primaryPersonal.crewModel.provider primaryPersonal.crewModel.name)
      (hostPolicy.dispatch or { })
  ))
  (row "model-policy" "host-policy-supervision-file" (
    expectEq "the host policy's supervisionFile pair"
      (pairOf primaryPersonal.firstmateModel.supervision.provider supervisionModelName)
      (hostPolicy.supervisionFile or { })
  ))
  (row "model-policy" "guest-policy-all-crew" {
    ok =
      builtins.all
        (
          role:
          (guestPolicy.${role} or { })
          == (pairOf guestPersonal.crewModel.provider guestPersonal.crewModel.name)
        )
        [
          "firstmate"
          "supervision"
          "crew"
          "settings"
          "dispatch"
          "supervisionFile"
        ];
    msg = "the guest model policy is ${builtins.toJSON guestPolicy}, expected every role to be the crew pair ${builtins.toJSON (pairOf guestPersonal.crewModel.provider guestPersonal.crewModel.name)}.";
  })
  (row "model-policy" "host-extension-linked" {
    ok = hostHomeFiles ? ".pi/agent/extensions/model-policy.ts";
    msg = "the host home does not link the model-policy pi extension, so no in-session warning can fire.";
  })
  (row "model-policy" "host-checker-linked" {
    ok = hostHomeFiles ? ".local/bin/model-policy-check";
    msg = "the host home does not link model-policy-check, so the wrapper cannot judge a launch against the model policy.";
  })
  (row "model-policy" "guest-extension-linked" {
    ok = guestHomeFiles ? ".pi/agent/extensions/model-policy.ts";
    msg = "the guest home does not link the model-policy pi extension, so a guest session cannot warn in-session.";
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
  (row "crew-sandbox-vault-launcher" "mini-uses-vault-launcher" {
    ok = miniPackage.name == "crew-sandbox-vault-launcher";
    msg = "the mini's crew-sandbox package is ${miniPackage.name}, expected the crew-sandbox-vault-launcher shim that execs /usr/local/bin/.crew-sandbox-wrapped; see modules/darwin/crew-sandbox.nix.";
  })
  (row "crew-sandbox-vault-launcher" "primary-uses-store-binary" {
    ok =
      primaryPackage.name != "crew-sandbox-vault-launcher"
      && primaryPackage.drvPath != miniPackage.drvPath;
    msg = "the primary's crew-sandbox package is ${primaryPackage.name}, expected the pinned store binary, not the mini's vault-launcher shim.";
  })

  # The declared egress allowlist. The file is `modules/darwin/egress-allow`; these
  # rows make a line without a reason, a wildcard or a host the file does not name
  # visible at check time rather than in a proxy deny log weeks later.
  (row "crew-sandbox-egress-allow" "file-parses" {
    ok = egressAllowLines != [ ] && egressAllowBadHosts == [ ];
    msg = "modules/darwin/egress-allow must name at least one host, each on its own line as one DNS name with no leading dot, no wildcard and no bare TLD; these lines are not: ${builtins.toJSON egressAllowBadHosts}";
  })
  (row "crew-sandbox-egress-allow" "every-line-has-a-reason" {
    ok = egressAllowBadReasons == [ ];
    msg = "every line of modules/darwin/egress-allow needs a reason beginning with `evidence:` or `provisional:` so a reader can justify or delete it; these lines have none: ${builtins.toJSON (map egressAllowHost egressAllowBadReasons)}";
  })
  (row "crew-sandbox-egress-allow" "no-duplicate-hosts" {
    ok = lib.unique egressAllowHosts == egressAllowHosts;
    msg = "modules/darwin/egress-allow names a host more than once: ${builtins.toJSON egressAllowHosts}";
  })
  (row "crew-sandbox-egress-allow" "service-passes-the-declared-file" {
    ok =
      egressAllowPath != null
      && lib.hasPrefix "/nix/store/" egressAllowPath
      && builtins.readFile egressAllowPath == egressAllowText;
    msg = "the proxy arguments do not carry modules/darwin/egress-allow as --egress-allow, so the proxy falls back to the example compiled into the binary or enforces a different list: ${builtins.toJSON egressAllowPath}";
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
]
++ map templateTextRow templateForbidden
++ [
  # A template that stops evaluating is the failure this check exists for: the
  # error names the module or option that moved, and this row fails rather than
  # reporting nothing. It forces the whole system derivation, not only the option
  # tree, so a broken home-manager option is caught here too.
  (row "add-a-machine-template" "evaluates" {
    ok = lib.hasPrefix "/nix/store/" templateDrvPath;
    msg = "hosts/_template/default.nix did not evaluate to a system derivation, so a machine copied from it cannot be built; the evaluation error above names the module or option that moved.";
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
++ lib.concatMap homeLinkRows (builtins.attrNames hostConfigs)
++ map optionDescriptionRow localOptions
++ map uncoveredFileRow uncoveredFiles
