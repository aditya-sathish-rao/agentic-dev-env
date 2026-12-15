# The platform every Darwin configuration is built for.
#
# With --impure this is the machine running the evaluation, which is what
# modules/darwin/configuration.nix has always meant: aarch64-darwin on an Apple Silicon
# Mac, x86_64-darwin on an Intel one. A gate on a machine of another system - the
# aarch64 Linux runner that runs the required check - sets
# AGENTIC_DEV_ENV_HOST_PLATFORM so it evaluates the configuration the Mac will actually
# run. Without that, the same configuration is evaluated as a Linux-shaped stand-in of
# itself and the Darwin-only packages it names are refused instead of evaluated:
# `mas`, through nix-darwin's Homebrew activation, and the pi harness. See ADR-0019.
let
  declared = builtins.getEnv "AGENTIC_DEV_ENV_HOST_PLATFORM";
in
if declared != "" then declared else builtins.currentSystem
