# Use the RTK packaged in the same flake-locked Nixpkgs as the rest of the home.
{ enabled }:
{ lib, pkgs, ... }:
let
  pilot = pkgs.writeShellScriptBin "pilot" ''
    export ADE_PILOT_EXTENSION=${../home/pilot/router.ts}
    ${builtins.readFile ../home/pilot/launch.sh}
  '';
in
lib.mkIf enabled {
  home.packages = [
    pkgs.rtk
    pilot
  ];
  home.file.".pi/agent/extensions/pilot-metrics.ts".source = ../home/pilot/metrics.ts;
}
