# The crew-sandbox host services, shared by every machine that runs a crew.
#
# The proxy holds the model key and the broker holds the GitHub App key; both read
# them from the vault at start-up. They are launchd user agents, so they start with
# a GUI login rather than at boot. See docs/host-split-plan.md for what that means
# on a headless host.
#
# The services are gated on `crew.targets` because they are only meaningful where a
# crew runs. A machine with no crew target at all - a plain workstation - should not
# hold a model key in a launchd agent.
{
  config,
  lib,
  pkgs,
  crew-sandbox,
  personal,
  hostName,
  ...
}:
let
  cfg = config.services.crew-sandbox;
  # The broker's repository policy comes from personal.nix, never from the example
  # compiled into the binary: that example names `crew-broker`, a repository the
  # operator does not have, so a real project's token request is refused by a policy
  # nobody chose. One `owner/name` per line is the format `--repos-allow` parses.
  #
  # `or` rather than a hard reference so a personal.nix written before these fields
  # existed still evaluates; the model-wiring check is what fails when they are
  # missing or still the example.
  repos = personal.githubApp.repos or [ ];
  installationId = personal.githubApp.installationId or "";
  # The proxy's host allowlist is this repository's declared file, not the example
  # compiled into the pinned binary: the example admits hosts no tracked build
  # fetches and carries no reason for any of them. It is copied into the store at
  # evaluation, so the agent reads a store path and never a working-tree file.
  egressAllow = builtins.path {
    path = ./egress-allow;
    name = "crew-sandbox-egress-allow";
  };
  # On the mini the services start through the Automic Vault Launcher Bundle
  # command instead of the Nix store binary, so the vault sees a Verified
  # Launcher and a Direct Access Rule (Allow Launcher) can pre-authorize the
  # two key reads. The upstream module only runs `${package}/bin/crew-sandbox`,
  # so this shim - same bin path, the bundle command exec'd with the caller's
  # arguments - leaves its flags and PATH untouched. The primary keeps the
  # store binary. The bundle snapshots the binary it was built from, so a
  # crew-sandbox pin bump changes the store path and needs the Launcher Bundle
  # recreated and the Allow Launcher rule re-checked; see
  # docs/guides/mini-bringup.md.
  vaultLauncherPackage = pkgs.runCommand "crew-sandbox-vault-launcher" { } ''
    mkdir -p $out/bin
    cat > $out/bin/crew-sandbox <<'EOS'
    #!/bin/sh
    exec /usr/local/bin/.crew-sandbox-wrapped "$@"
    EOS
    chmod +x $out/bin/crew-sandbox
  '';
  selectedPackage =
    if hostName == "mini" then vaultLauncherPackage else crew-sandbox.packages.aarch64-darwin.default;
in
{
  # The services are needed by the `vm` target: the guest reaches the gateway
  # through the host proxy. `host` needs them too, because that is where the host
  # crew runs.
  services.crew-sandbox = lib.mkIf (config.crew.targets != [ ]) {
    enable = true;
    package = selectedPackage;
    # The upstream the host proxy forwards model traffic to, and the vault secret
    # holding that upstream's API key. Both follow the crew model
    # (personal.crewModel): the gateway exists for guest crewmates, while the
    # first mate talks to its own provider directly and never crosses it. Save
    # the key first (`av save <keySecret>`): the proxy agent reads it from the
    # vault at start-up.
    proxy = {
      upstream = personal.crewModel.upstream;
      keySecret = personal.crewModel.keySecret;
      # One host and one reason per line; see the file for the format and for
      # which entries are provisional until task C5's guest run confirms them.
      allowFile = egressAllow;
    };
    broker = {
      appID = personal.githubApp.id;
      # A file, always: `reposAllow = null` would fall back to the embedded example,
      # and an empty policy is a failure the broker reports rather than a policy
      # nobody chose.
      reposAllow = pkgs.writeText "repos-allow" (lib.concatStringsSep "\n" repos);
      # The module has no installation option, so the flag goes through extraArgs.
      # `--installation` pins the App installation the tokens are minted for; an
      # empty value lets the broker discover the only installation itself.
      extraArgs = [
        "--installation"
        installationId
      ];
    };
  };

  # The module's wrapper prepends its own packages to PATH and inherits the rest.
  # launchd hands an agent /usr/bin:/bin:/usr/sbin:/sbin, which does not contain
  # /usr/local/bin, so `av` - the vault CLI both services shell out to - is not
  # found and the model gateway and broker both fail to start.
  launchd.user.agents = lib.mkIf cfg.enable {
    crew-sandbox-proxy.serviceConfig.EnvironmentVariables.PATH = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    crew-sandbox-broker.serviceConfig.EnvironmentVariables.PATH = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
  };
}
