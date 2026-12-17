# The guest's pi configuration, derived from this machine's personal.nix.
#
# crew-sandbox's guest module ships a DeepSeek-shaped default. This overrides both
# files so the guest's provider and model are the crew model
# (personal.crewModel) - the ones the host gateway forwards to - instead of a
# vendor the operator may no longer hold a key for. The guest runs crewmates,
# so it follows the crew model, not the first mate's.
#
# The gateway is OpenAI-compatible only (GET /models, POST /chat/completions), so
# the provider is declared with `api = "openai-completions"`. The key is the
# guest's own token file; the real model key never enters the VM.
{ personal, lib, ... }:
let
  gateway = "http://host.lima.internal:3130/model";
  crewPair = {
    provider = personal.crewModel.provider;
    model = personal.crewModel.name;
  };
in
{
  # One attrset for every file below: repeated `home.file` assignments are
  # the same option spelled out, and statix reads them as repeated keys.
  home.file = {
    # mkForce replaces the whole entry, including the module's `source = ./models.json`.
    # home-manager then renders `text` to a store file and points `source` at it.
    ".pi/agent/models.json" = lib.mkForce {
      text = builtins.toJSON {
        "$schema" = "https://pi.dev/schemas/models.schema.json";
        providers.${personal.crewModel.provider} = {
          api = "openai-completions";
          baseUrl = gateway;
          apiKey = "!cat /etc/crew-model-token";
        };
      };
    };

    # The guest runs only crewmates, so every role in its model policy is the
    # crew model: the values its settings.json, dispatch config and
    # supervision pin carry (below and in guest-fleet.nix), and the only pair
    # its pi extension will accept without warning. Rendered like the two
    # files either side of it, for the same reason.
    ".config/agentic-dev-env/model-policy.json".text = builtins.toJSON {
      firstmate = crewPair;
      supervision = crewPair;
      crew = crewPair;
      settings = crewPair;
      dispatch = crewPair;
      supervisionFile = crewPair;
    };

    # The same in-session model-policy warning the host loads, from the one
    # tracked extension file. The guest's pi auto-discovers global extensions
    # under ~/.pi/agent/extensions, beside the settings it renders below.
    ".pi/agent/extensions/model-policy.ts".source = ../../home/.pi/agent/extensions/model-policy.ts;

    ".pi/agent/settings.json" = lib.mkForce {
      text = builtins.toJSON {
        "$schema" = "https://pi.dev/schemas/settings.schema.json";
        defaultProvider = personal.crewModel.provider;
        defaultModel = personal.crewModel.name;
        defaultThinkingLevel = personal.crewModel.thinkingLevel;
      };
    };
  };
}
