# The flake's checks.
#
# Every row in ./invariants.nix becomes its own derivation, named
# `<group>-<clause>`, so a failure exits with that row's message instead of one
# boolean per check. Each group also keeps a check of the group's own name, because
# docs and ADRs cite those; it depends on its clauses rather than restating them, so
# a broken clause fails both and only the clause carries the explanation.
#
# Built rather than thrown: a throw during evaluation surfaces as an opaque
# "attribute does not exist" instead of the message.
#
# The rows are decided by evaluation, so they are built for whichever system the gate
# runs on and a Linux runner asserts them without a Darwin builder. Only
# `graphify-grammars-load` asks for Darwin: it imports the grammar modules, so it is a
# build of the thing that breaks, not a comparison of values (ADR-0013).
{
  pkgs,
  guestHome,
  guestHost,
  guestPersonal,
  primary,
  primaryPersonal,
  mini,
  template,
}:
let
  inherit (pkgs) lib;

  invariants = import ./invariants.nix {
    inherit
      lib
      guestHome
      guestHost
      guestPersonal
      primary
      primaryPersonal
      mini
      template
      ;
  };

  groups = lib.unique (map (row: row.group) invariants);
  clausesOf = group: builtins.filter (row: row.group == group) invariants;
  nameOf = row: "${row.group}-${row.clause}";

  mkInvariant =
    row:
    pkgs.runCommand "agentic-dev-env-${nameOf row}" { } (
      if row.ok then
        ''
          mkdir -p $out
        ''
      else
        # The message is text to print, never something this derivation consumes. A
        # store path quoted inside it would otherwise become a build input, and a gate
        # on one system would try to build the other system's path just to print a
        # sentence about it.
        ''
          echo ${lib.escapeShellArg (builtins.unsafeDiscardStringContext row.msg)} >&2
          exit 1
        ''
    );

  mkGroup =
    group:
    pkgs.runCommand "agentic-dev-env-${group}"
      {
        buildInputs = map mkInvariant (clausesOf group);
      }
      ''
        mkdir -p $out
      '';

  byName = rows: lib.listToAttrs (map (row: lib.nameValuePair (nameOf row) (mkInvariant row)) rows);
in
byName invariants
// lib.listToAttrs (map (group: lib.nameValuePair group (mkGroup group)) groups)
// lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "aarch64-darwin") {
  # nixpkgs' darwin grammar bindings each name their parser dependency as the bare
  # string "parser" until fixGrammarDylibs rewrites them, so every binding resolves
  # against whichever grammar loaded first. It only shows with two grammars in one
  # process, which a build-only gate cannot see: this imports four. See ADR-0013.
  # It is a build, not a row, because importing the grammars is the assertion. Darwin
  # only: the bug is in the darwin wheels, and building this elsewhere would compile
  # every grammar to prove nothing about it.
  graphify-grammars-load =
    pkgs.runCommand "agentic-dev-env-graphify-grammars-load"
      {
        nativeBuildInputs = [
          (import ../nix/crew-tools/default.nix { inherit pkgs; }).graphify.env
        ];
      }
      ''
        python3 - <<'PY'
        from importlib.metadata import version
        import tree_sitter_bash, tree_sitter_go, tree_sitter_python, tree_sitter_rust
        for mod in (tree_sitter_bash, tree_sitter_go, tree_sitter_python, tree_sitter_rust):
            assert mod.language() is not None, mod.__name__
        print("graphifyy", version("graphifyy"))
        PY
        mkdir -p $out
      '';
}
