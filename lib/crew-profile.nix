# Pi settings select the first mate on the host. Pass worker effort explicitly
# during the experiment so the host and the guest use the same dispatch flags.
{ lib, personal }:
let
  inherit (personal) crewModel;
  enabled = personal.pilot.enable or false;
  supported = [
    "low"
    "medium"
    "high"
    "xhigh"
    "max"
  ];
in
assert lib.assertMsg (
  !enabled || builtins.elem crewModel.thinkingLevel supported
) "Pilot requires a crewModel.thinkingLevel supported by Firstmate dispatch.";
{
  harness = "pi";
  inherit (crewModel) provider;
  model = crewModel.name;
}
// lib.optionalAttrs enabled { effort = crewModel.thinkingLevel; }
