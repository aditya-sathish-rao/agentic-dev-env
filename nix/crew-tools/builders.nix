# Four builders cover all ten artifacts: npmCli, releaseBinary, plainBinary and
# pythonPackage. The npm tarballs ship dist/, so no build script runs; the
# release archives contain one static Go binary each.
{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  buildNpmPackage,
  nodejs_24,
  python3,
  makeWrapper,
  ...
}:
let
  systems = [
    "aarch64-darwin"
    "x86_64-darwin"
    "aarch64-linux"
    "x86_64-linux"
  ];

  npmCli =
    {
      name,
      version,
      tarballHash,
      npmDepsHash,
      bin,
      ...
    }:
    buildNpmPackage {
      pname = name;
      inherit version;
      src = fetchurl {
        url = "https://registry.npmjs.org/${name}/-/${name}-${version}.tgz";
        hash = tarballHash;
      };
      inherit npmDepsHash;
      npmBuildScript = "";
      dontNpmBuild = true;
      postPatch = ''
        cp ${./locks/${name}/package-lock.json} package-lock.json
      '';
      nativeBuildInputs = [ makeWrapper ];
      installPhase = ''
        runHook preInstall

        mkdir -p $out/lib/node_modules/${name}
        cp -R . $out/lib/node_modules/${name}/
        chmod +x $out/lib/node_modules/${name}/package.json 2>/dev/null || true

        packageBin=$(node -p 'Object.values(require("./package.json").bin)[0]')
        chmod +x "$out/lib/node_modules/${name}/$packageBin"
        makeWrapper ${nodejs_24}/bin/node $out/bin/${bin} \
          --add-flags "$out/lib/node_modules/${name}/$packageBin" \
          --set NODE_PATH "$out/lib/node_modules/${name}/node_modules"

        runHook postInstall
      '';
      meta = {
        mainProgram = bin;
        platforms = systems;
      };
    };

  releaseBinary =
    {
      name,
      version,
      hash,
      ...
    }:
    let
      system = stdenv.hostPlatform.system;
      os = if lib.strings.hasSuffix "darwin" system then "darwin" else "linux";
      arch = if lib.strings.hasPrefix "aarch64" system then "arm64" else "amd64";
      asset = "${name}-v${version}-${os}-${arch}.tar.gz";
    in
    stdenv.mkDerivation {
      pname = name;
      inherit version;
      src = fetchurl {
        url = "https://github.com/kunchenguid/${name}/releases/download/v${version}/${asset}";
        hash = hash.${system};
      };
      sourceRoot = ".";
      installPhase = ''
        runHook preInstall
        mkdir -p $out/bin
        install -m 0755 ${name} $out/bin/${name}
        runHook postInstall
      '';
      meta = {
        mainProgram = name;
        platforms = systems;
      };
    };
  # herdr publishes a bare binary per platform, not an archive, and from its own
  # org rather than kunchenguid's. It is not in nixpkgs, so it is pinned here like
  # the rest of the crew tooling (ADR-0009).
  #
  # The macOS asset is adhoc-signed, and the store copy loses the executable bit
  # that the download carried, so install sets it explicitly.
  plainBinary =
    {
      name,
      version,
      owner,
      hash,
      ...
    }:
    let
      system = stdenv.hostPlatform.system;
      os = if lib.strings.hasSuffix "darwin" system then "macos" else "linux";
      arch = if lib.strings.hasPrefix "aarch64" system then "aarch64" else "x86_64";
      asset = "${name}-${os}-${arch}";
    in
    stdenv.mkDerivation {
      pname = name;
      inherit version;
      src = fetchurl {
        url = "https://github.com/${owner}/${name}/releases/download/v${version}/${asset}";
        hash = hash.${system};
      };
      dontUnpack = true;
      installPhase = ''
        runHook preInstall
        mkdir -p $out/bin
        install -m 0755 $src $out/bin/${name}
        runHook postInstall
      '';
      meta = {
        mainProgram = name;
        platforms = systems;
      };
    };
  # nixpkgs links each python grammar binding against its grammar's `parser`
  # dylib, but on darwin the linker records the dependency as the literal name
  # "parser" rather than an absolute store path: build-grammar.nix builds the
  # dylib without a .dylib suffix, so fixDarwinDylibNames never rewrites it. All
  # bindings then resolve against whichever grammar loaded first, so only the
  # first language in a run works and every other one dies with "Symbol not
  # found: _tree_sitter_<lang>". A per-package check cannot see it, because it
  # only reproduces when two grammars are imported in one process. Point each
  # binding at its own grammar, which the package's __init__.py already names.
  fixGrammarDylibs =
    drv:
    drv.overrideAttrs (old: {
      postFixup =
        (old.postFixup or "")
        + lib.optionalString stdenv.isDarwin ''
          for init in $out/lib/python*/site-packages/tree_sitter_*/__init__.py; do
            [[ -e "$init" ]] || continue
            parser=$(sed -n 's/^parser = "\(.*\)"/\1/p' "$init")
            [[ -n "$parser" ]] || continue
            for so in "$(dirname "$init")"/_binding*.so; do
              install_name_tool -change parser "$parser" "$so"
            done
          done
        '';
    });

  # A Python CLI built from its GitHub tag. graphify is the only one, and it is
  # not in the pinned nixpkgs, so it is pinned here like the rest of the crew
  # tooling (ADR-0009).
  #
  # The output is a python3.withPackages environment, not the bare derivation.
  # graphify re-execs itself as `python -m graphify` to pin PYTHONHASHSEED, and
  # under a plain console-script wrapper that re-exec starts the store
  # interpreter with no sys.path and dies with "No module named graphify". A
  # withPackages environment carries a PYTHONPATH that survives the re-exec, so
  # the determinism guarantee is kept rather than skipped.
  pythonPackage =
    {
      name,
      version,
      hash,
      ...
    }:
    let
      graphify = python3.pkgs.buildPythonPackage {
        pname = name;
        inherit version;
        pyproject = true;
        src = fetchFromGitHub {
          owner = "Graphify-Labs";
          repo = "graphify";
          tag = "v${version}";
          inherit hash;
        };
        build-system = [ python3.pkgs.setuptools ];
        # The declared bounds drift from nixpkgs for five grammars, not the
        # three upstream relaxes: fortran, groovy and kotlin, plus lua and zig.
        pythonRelaxDeps = [
          "tree-sitter-fortran"
          "tree-sitter-groovy"
          "tree-sitter-kotlin"
          "tree-sitter-lua"
          "tree-sitter-zig"
        ];
        # Upstream declares setuptools>=83.0.0 in build-system.requires and
        # nixpkgs has 80.10.1, so pypa/build refuses the wheel without this.
        pypaBuildFlags = [ "--skip-dependency-check" ];
        dependencies =
          with python3.pkgs;
          [
            networkx
            numpy
            rapidfuzz
            pyyaml
            tree-sitter
          ]
          ++ lib.map (g: fixGrammarDylibs python3.pkgs.tree-sitter-grammars.${g}) [
            # Every grammar this version declares except tree-sitter-objc,
            # which is not in nixpkgs. Keep in sync with the pinned version.
            "tree-sitter-bash"
            "tree-sitter-c"
            "tree-sitter-c-sharp"
            "tree-sitter-cpp"
            "tree-sitter-elixir"
            "tree-sitter-fortran"
            "tree-sitter-go"
            "tree-sitter-groovy"
            "tree-sitter-java"
            "tree-sitter-javascript"
            "tree-sitter-json"
            "tree-sitter-julia"
            "tree-sitter-kotlin"
            "tree-sitter-lua"
            "tree-sitter-php"
            "tree-sitter-powershell"
            "tree-sitter-python"
            "tree-sitter-ruby"
            "tree-sitter-rust"
            "tree-sitter-scala"
            "tree-sitter-swift"
            "tree-sitter-typescript"
            "tree-sitter-verilog"
            "tree-sitter-zig"
          ];
        # The distribution is `graphifyy`; the attribute and command are
        # `graphify`, so the metadata check cannot resolve it.
        dontCheckPythonMetadata = true;
        dontCheckRuntimeDeps = true;
        pythonImportsCheck = [ "graphify" ];
      };
      env = python3.withPackages (_: [ graphify ]);
    in
    # Expose only graphify's own commands. A withPackages environment also puts
    # python3, idle, pydoc and f2py on PATH, and the crew-tools buildEnv would
    # then hand the crew a second Python interpreter beside the pinned one.
    stdenv.mkDerivation {
      pname = name;
      inherit version;
      dontUnpack = true;
      nativeBuildInputs = [ makeWrapper ];
      installPhase = ''
        runHook preInstall
        mkdir -p $out/bin
        for bin in ${name} ${name}-mcp; do
          if [[ -x ${env}/bin/$bin ]]; then
            makeWrapper ${env}/bin/$bin $out/bin/$bin
          fi
        done
        runHook postInstall
      '';
      passthru = {
        inherit graphify env;
      };
      meta = {
        mainProgram = name;
        platforms = systems;
      };
    };
in
{
  inherit
    npmCli
    releaseBinary
    plainBinary
    pythonPackage
    ;
}
