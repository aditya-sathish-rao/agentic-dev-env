# The machine owner's personal values, in one file.
#
# `personal.nix` at the repo root is gitignored: it holds the model and provider,
# the vault secret that holds the model key, the proxy upstream, the GitHub App id
# and the firstmate fork. Copy `personal.nix.example` to `personal.nix` and edit.
# A secret's NAME belongs there; its value belongs in Automic Vault.
#
# The file is imported by absolute path because a flake in a git repository only
# sees tracked files, and personal.nix is deliberately untracked. rebuild.sh and
# .githooks/check export AGENTIC_DEV_ENV_PERSONAL for that reason. When it is
# absent the generic defaults below apply, so a fresh clone still evaluates.
#
# The merged value also carries `_placeholders`: the dotted attribute paths that
# still hold one of the generic defaults below, so a partial file that leaves the
# provider, the model, the key secret, the App id or the upstream unset is visible
# instead of silent. It only reports them; nothing here fails on them.
let
  path = builtins.getEnv "AGENTIC_DEV_ENV_PERSONAL";

  # Substrings that only a placeholder contains. A real value that happens to
  # contain one of them is reported too, which is the safe direction to be wrong.
  # lib.hasInfix is not a builtin and this file evaluates with a bare `nix eval`,
  # so the substring scan is written out.
  hasInfix =
    needle: haystack:
    let
      needleLength = builtins.stringLength needle;
      last = builtins.stringLength haystack - needleLength;
    in
    last >= 0
    && builtins.any (i: builtins.substring i needleLength haystack == needle) (
      builtins.genList (i: i) (last + 1)
    );

  placeholderMarkers = [
    "<provider>"
    "<model>"
    "<app-id>"
    "MODEL_API_KEY"
    "api.example.com"
  ];

  defaults = {
    model = {
      provider = "<provider>";
      name = "<model>";
      thinkingLevel = "high";
      keySecret = "MODEL_API_KEY";
      upstream = "https://api.example.com";
      supervision = {
        provider = "<provider>";
        name = "<model>";
        thinkingLevel = "low";
      };
    };
    githubApp.id = "<app-id>";
    firstmate = {
      fork = "";
      upstream = "https://github.com/kunchenguid/firstmate";
    };
  };

  # A partial personal.nix is enough: anything it omits keeps the default above.
  # Written out rather than using lib.recursiveUpdate so this file evaluates with
  # a bare `nix eval`, which rebuild.sh relies on before the flake is built.
  merge =
    base: over:
    base
    // builtins.mapAttrs (
      name: value:
      if builtins.isAttrs value && builtins.hasAttr name base && builtins.isAttrs base.${name} then
        merge base.${name} value
      else
        value
    ) over;

  merged = merge defaults (if path != "" && builtins.pathExists path then import path else { });

  # Every string leaf, as `{ path = "model.provider"; value = "..."; }`, where the
  # path is the dotted attribute path a person would edit. Attrsets recurse;
  # anything that is not a string in the end is skipped rather than guessed at.
  leaves =
    prefix: value:
    if builtins.isAttrs value then
      builtins.concatLists (
        builtins.map (name: leaves (prefix ++ [ name ]) value.${name}) (builtins.attrNames value)
      )
    else if builtins.isString value then
      [
        {
          path = builtins.concatStringsSep "." prefix;
          inherit value;
        }
      ]
    else
      [ ];

  placeholders = builtins.filter (
    leaf: builtins.any (marker: hasInfix marker leaf.value) placeholderMarkers
  ) (leaves [ ] merged);
in
merged // { _placeholders = map (leaf: leaf.path) placeholders; }
