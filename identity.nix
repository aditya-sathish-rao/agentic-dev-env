# Deliberately impure: the tree follows whoever runs it, so the flake is evaluated
# with --impure and these values come from the environment (rebuild.sh exports the
# AGENTIC_DEV_ENV_* variables; the plain USER/HOME are a convenience for manual nix eval).
let
  # getEnv returns "" for an unset variable, so empty counts as unset.
  envUser = builtins.getEnv "AGENTIC_DEV_ENV_USER";
  envHome = builtins.getEnv "AGENTIC_DEV_ENV_HOME";
  runningUser = builtins.getEnv "USER";
  runningHome = builtins.getEnv "HOME";

  username = if envUser != "" then envUser else runningUser;
  homeDirectory = if envHome != "" then envHome else runningHome;

  # The environment may only confirm the identity of the process that is already
  # running; it may never name a different account or home. rebuild.sh enforces the
  # same rule before evaluation, and this keeps a direct `nix eval` from silently
  # configuring a different login.
  envMismatch =
    (envUser != "" && envUser != runningUser) || (envHome != "" && envHome != runningHome);

  host =
    let
      value = builtins.getEnv "AGENTIC_DEV_ENV_HOST";
    in
    if value != "" then value else username;
in
if envMismatch then
  throw ''
    identity.nix: the configured identity does not match the account running this evaluation.
      configured: ${username} (home ${homeDirectory})
      running:    ${runningUser} (home ${runningHome})
    AGENTIC_DEV_ENV_USER and AGENTIC_DEV_ENV_HOME may only name the account and
    home of the process evaluating the flake. Unset them, or run ./rebuild.sh as
    the account it should configure.
  ''
else if username == "" || homeDirectory == "" then
  throw ''
    identity.nix: could not determine the username or home directory from the environment.
    Run ./rebuild.sh, which evaluates this flake with --impure and exports
    AGENTIC_DEV_ENV_USER, AGENTIC_DEV_ENV_HOME and AGENTIC_DEV_ENV_HOST.
  ''
else
  {
    inherit username homeDirectory host;
  }
