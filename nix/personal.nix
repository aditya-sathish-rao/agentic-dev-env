# The machine owner's personal values: one shared file, plus a per-host overlay.
#
# `personal.nix` at the repo root is gitignored: it holds the first mate's model
# and the crew's model (two blocks, because they need not be the same model),
# the vault secret names holding their keys, the proxy upstream the crew model
# is forwarded to, the GitHub App id and the firstmate fork. Copy
# `personal.nix.example` to `personal.nix` and edit. A secret's NAME belongs
# there; its value belongs in Automic Vault.
#
# A value that genuinely differs between machines goes in `personal.<host>.nix`
# beside it, where <host> is the configuration name flake.nix builds (primary or
# mini). This loader merges, in order, the generic defaults below, personal.nix,
# then personal.<host>.nix, so the overlay wins on that host alone and every other
# host keeps the shared value. Both files are gitignored by anchored rules. See
# docs/adr/0017-personal-values-per-host-overlay.md.
#
# The host arrives as an argument because it is the same name the modules receive:
# flake.nix hands in the configuration name rather than this file guessing it from
# the environment. Imported with no host, the overlay is skipped.
#
# The file is imported by absolute path because a flake in a git repository only
# sees tracked files, and personal.nix is deliberately untracked. rebuild.sh and
# .githooks/check export AGENTIC_DEV_ENV_PERSONAL for that reason. When it is
# absent the generic defaults below apply, so a fresh clone still evaluates.
#
# The merged value also carries `_placeholders`: the dotted attribute paths that
# still hold one of the generic defaults below, so a partial file that leaves a
# provider, a model, a key secret, the App id or the upstream unset is visible
# instead of silent. It is computed over the merged result, so a placeholder left
# in either file is reported. It only reports them; nothing here fails on them.
{
  host ? "",
}:
let
  path = builtins.getEnv "AGENTIC_DEV_ENV_PERSONAL";

  # The overlay sits beside the shared file, so a caller that points
  # AGENTIC_DEV_ENV_PERSONAL at a fixture directory gets its overlays too.
  overlayPath =
    if path == "" || host == "" then "" else "${builtins.dirOf path}/personal.${host}.nix";

  readIfPresent = file: if file != "" && builtins.pathExists file then import file else { };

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
    # The first mate's own model: what `mate` starts, what settings.json
    # defaults to, and what the supervision branch follows. It talks to its
    # provider directly, so it carries no proxy upstream.
    firstmateModel = {
      provider = "<provider>";
      name = "<model>";
      thinkingLevel = "high";
      keySecret = "MODEL_API_KEY";
      supervision = {
        provider = "<provider>";
        name = "<model>";
        thinkingLevel = "low";
      };
    };
    # The crew's model: what crewmate panes and the guest run. The host proxy
    # forwards it to `upstream` and holds `keySecret`; the guest never sees it.
    crewModel = {
      provider = "<provider>";
      name = "<model>";
      thinkingLevel = "high";
      keySecret = "CREW_MODEL_API_KEY";
      upstream = "https://api.example.com";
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

  merged = merge (merge defaults (readIfPresent path)) (readIfPresent overlayPath);

  # Every string leaf, as `{ path = "firstmateModel.provider"; value = "..."; }`, where the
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
