#!/usr/bin/env bash
# shellcheck disable=SC2088 # expected warning text keeps literal tilde paths
# Prove the split model policy warns where a person would see it, and stays
# silent where the policy is followed:
#
# - model-policy-check against the generated files (settings, dispatch,
#   supervision pin) and against launched/running pairs, including the
#   stale-session shape: openrouter running a DeepSeek model.
# - the pi wrapper at launch: a drifted settings.json, a stale explicit
#   model, and a bare other-provider launch each warn on stderr and in the
#   log while the harness still runs; compliant launches are silent.
# - the pi extension's pure checks under node, pinned to the same literal
#   expectations as the checker (session_start and model_select both judge
#   through violationsForActive).
#
# Everything runs against scratch homes and stub binaries on PATH, through
# the scripts' real entry points, so the assertions are observable
# behaviour: exit status, printed warnings, the log, and whether the
# harness ran.
set -u

root=$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)
checker="$root/home/.local/bin/model-policy-check"
wrapper="$root/home/.local/bin/pi"
extension="$root/home/.pi/agent/extensions/model-policy.ts"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() {
  printf 'model-policy.test: %s\n' "$*" >&2
  exit 1
}

# A policy fixture with every role distinct, so a mix-up between roles is
# visible as a wrong verdict rather than passing by coincidence.
make_home() { # dir
  local dir=$1
  mkdir -p "$dir/.config/agentic-dev-env" "$dir/.pi/agent" "$dir/firstmate/config"
  cat >"$dir/.config/agentic-dev-env/model-policy.json" <<'JSON'
{"firstmate":{"provider":"deepseek","model":"deepseek-flash"},"supervision":{"provider":"deepseek","model":"deepseek-flash-mini"},"crew":{"provider":"openrouter","model":"meta/muse-ember-1.1"},"settings":{"provider":"deepseek","model":"deepseek-flash"},"dispatch":{"provider":"openrouter","model":"meta/muse-ember-1.1"},"supervisionFile":{"provider":"deepseek","model":"deepseek-flash-mini"}}
JSON
  printf '%s' '{"defaultProvider":"deepseek","defaultModel":"deepseek-flash"}' >"$dir/.pi/agent/settings.json"
  printf '%s' '{"shared_quota":true,"default":[{"harness":"pi","provider":"openrouter","model":"meta/muse-ember-1.1"}]}' >"$dir/firstmate/config/crew-dispatch.json"
  printf 'deepseek/deepseek-flash-mini\n' >"$dir/firstmate/config/supervision-branch-model"
}

home="$work/home"
make_home "$home"

# Run the checker in a scratch home; $1 is the expected exit status, the
# rest is an expected substring ('' for silent), then the checker args.
expect_checker() {
  local want_status=$1 want_text=$2 desc=$3
  shift 3
  local out status
  # XDG dirs are pinned to the scratch home, not just HOME: a runner that
  # exports XDG_CONFIG_HOME (CI does) would otherwise send the checker to
  # the real config dir, where no policy file exists and nothing is judged.
  if out=$(HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.local/state" ADE_MODEL_POLICY_NOTIFY=1 "$checker" "$@" 2>&1); then status=0; else status=$?; fi
  [[ $status -eq $want_status ]] ||
    fail "$desc: expected exit $want_status, got $status: $out"
  if [[ -z $want_text ]]; then
    [[ -z $out ]] || fail "$desc: expected silence, got: $out"
  else
    [[ $out == *"$want_text"* ]] || fail "$desc: expected output containing '$want_text', got: $out"
  fi
}

# --- generated files ---------------------------------------------------------
expect_checker 0 '' 'compliant generated files'
printf '%s' '{"defaultProvider":"openrouter","defaultModel":"deepseek-v4.1-flash-1214"}' >"$home/.pi/agent/settings.json"
expect_checker 1 '~/.pi/agent/settings.json names openrouter/deepseek-v4.1-flash-1214, expected deepseek/deepseek-flash' 'settings drift to the stale pair'
make_home "$home"
printf '%s' '{"shared_quota":true,"default":[{"harness":"pi","provider":"deepseek","model":"deepseek-flash"}]}' >"$home/firstmate/config/crew-dispatch.json"
expect_checker 1 '~/firstmate/config/crew-dispatch.json names deepseek/deepseek-flash, expected openrouter/meta/muse-ember-1.1' 'dispatch drift to the firstmate pair'
make_home "$home"
printf 'openrouter/deepseek-v4.1-flash-1214\n' >"$home/firstmate/config/supervision-branch-model"
expect_checker 1 '~/firstmate/config/supervision-branch-model names openrouter/deepseek-v4.1-flash-1214, expected deepseek/deepseek-flash-mini' 'supervision pin drift'
make_home "$home"
rm "$home/.pi/agent/settings.json"
expect_checker 1 '~/.pi/agent/settings.json is missing, expected it to name deepseek/deepseek-flash' 'missing settings'
make_home "$home"

# --- placeholder and missing policies ---------------------------------------
lt=$(printf '\074')
gt=$(printf '\076')
printf '{"firstmate":{"provider":"%sprovider%s","model":"%smodel%s"}}' "$lt" "$gt" "$lt" "$gt" >"$home/.config/agentic-dev-env/model-policy.json"
expect_checker 0 '' 'placeholder policy judges no files'
expect_checker 0 '' 'placeholder policy passes a firstmate pair' --active --provider deepseek --model deepseek-flash
expect_checker 1 'is not allowed: OpenRouter may only run the crew model named in the model policy' 'placeholder policy still judges openrouter' --active --provider openrouter --model deepseek-v4.1-flash-1214
rm "$home/.config/agentic-dev-env/model-policy.json"
expect_checker 0 '' 'missing policy judges no files'
expect_checker 0 '' 'missing policy passes a non-openrouter pair' --active --provider kimi --model kimi-k2
expect_checker 1 'is not allowed: OpenRouter may only run the crew model named in the model policy' 'missing policy still judges openrouter' --active --provider openrouter --model deepseek-v4.1-flash-1214
make_home "$home"

# --- active pairs -------------------------------------------------------------
expect_checker 0 '' 'union: firstmate pair' --active --provider deepseek --model deepseek-flash
expect_checker 0 '' 'union: crew pair' --active --provider openrouter --model meta/muse-ember-1.1
expect_checker 0 '' 'union: supervision pair' --active --provider deepseek --model deepseek-flash-mini
expect_checker 1 'openrouter/meta/muse-ember-2.0 is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)' 'a later ember version is not the crew pair' --active --provider openrouter --model meta/muse-ember-2.0
expect_checker 0 '' 'the free-tier slug of the crew pair' --active --provider openrouter --model meta/muse-ember-1.1:free
expect_checker 1 'openrouter/meta/muse-ember-1.1:batch is not in the model policy' 'a batch-routing variant is not the crew pair' --active --provider openrouter --model meta/muse-ember-1.1:batch
expect_checker 1 'openrouter/deepseek-v4.1-flash-1214 is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)' 'the stale pre-rebuild pair' --active --provider openrouter --model deepseek-v4.1-flash-1214
expect_checker 1 'openrouter/meta/llama-3 is not in the model policy' 'openrouter running another vendor model' --active --provider openrouter --model meta/llama-3
expect_checker 1 'kimi/kimi-k2 is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1' 'a fallback provider pair' --active --provider kimi --model kimi-k2
expect_checker 1 'openrouter/meta/muse-ember-1.1 is not the firstmate model in the model policy' 'firstmate role on the crew model' --active --role firstmate --provider openrouter --model meta/muse-ember-1.1
expect_checker 1 'deepseek/deepseek-flash is not the crew model in the model policy' 'crew role on the firstmate model' --active --role crew --provider deepseek --model deepseek-flash
expect_checker 0 '' 'crew role on the supervision pair' --active --role crew --provider deepseek --model deepseek-flash-mini
expect_checker 1 'openrouter/meta/muse-ember-9.9 is not the crew model in the model policy (expected: openrouter/meta/muse-ember-1.1, deepseek/deepseek-flash-mini)' 'crew role on a later ember version' --active --role crew --provider openrouter --model meta/muse-ember-9.9
expect_checker 1 'provider kimi is not a provider in the policy model policy (allowed pairs: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)' 'provider named, no model' --active --provider kimi
expect_checker 1 'openrouter launched without an explicit model; OpenRouter may only run the crew model named in the model policy' 'openrouter named, no model' --active --provider openrouter
expect_checker 0 '' 'bare exact crew model id' --active --model meta/muse-ember-1.1
expect_checker 1 'meta/muse-ember is not a model in the policy policy' 'bare older ember id' --active --model meta/muse-ember
expect_checker 1 'is not a model in the policy policy' 'bare unknown model id' --active --model something-else
expect_checker 0 '' 'neither provider nor model' --active

# --- the pi wrapper at launch -------------------------------------------------
stub_bin="$work/stub-bin"
whome="$work/whome"
mkdir -p "$stub_bin" "$whome/.local/bin" "$whome/.config/agentic-dev-env"
make_home "$whome"
printf 'FIRSTMATE_API_KEY\n' >"$whome/.config/agentic-dev-env/firstmate-model-key-secret"
printf 'CREW_API_KEY\n' >"$whome/.config/agentic-dev-env/crew-model-key-secret"
cp "$checker" "$whome/.local/bin/model-policy-check"
chmod +x "$whome/.local/bin/model-policy-check"

cat >"$stub_bin/pi" <<EOF2
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$work/ran"
printf '%s' "\${ADE_PI_ROLE:-}" >"$work/role"
printf '%s' "\${CREW_API_KEY:-}" >"$work/injected-crew"
printf '%s' "\${FIRSTMATE_API_KEY:-}" >"$work/injected-firstmate"
EOF2
chmod +x "$stub_bin/pi"

cat >"$stub_bin/av" <<EOF2
#!/usr/bin/env bash
[[ ! -e "$work/av-called" ]] || { echo 'av: called twice' >&2; exit 65; }
printf '%s\n' "\$*" >"$work/av-called"
[[ \${1:-} == inject ]] || exit 64
shift
name=\${1#+}
shift
[[ \${1:-} == -- ]] && shift
export "\${name}=injected-value"
exec "\$@"
EOF2
chmod +x "$stub_bin/av"

log_file="$whome/.local/state/agentic-dev-env/model-policy.log"
wreset() {
  rm -f "$work/ran" "$work/role" "$work/av-called" "$work/injected-crew" "$work/injected-firstmate" "$log_file"
  make_home "$whome"
  printf 'FIRSTMATE_API_KEY\n' >"$whome/.config/agentic-dev-env/firstmate-model-key-secret"
  printf 'CREW_API_KEY\n' >"$whome/.config/agentic-dev-env/crew-model-key-secret"
}
wlaunch() {
  HOME="$whome" XDG_CONFIG_HOME="$whome/.config" XDG_STATE_HOME="$whome/.local/state" PATH="$stub_bin:$PATH" ADE_MODEL_POLICY_NOTIFY=1 "$wrapper" "$@"
}
expect_launch() { # description, expected warning substring ('' for none); args follow
  local desc=$1 want=$2
  shift 2
  local out status warnings
  if out=$(wlaunch "$@" 2>&1); then status=0; else status=$?; fi
  [[ $status -eq 0 ]] || fail "$desc: launch failed with $status: $out"
  [[ -e $work/ran ]] || fail "$desc: the harness did not run"
  warnings=$(printf '%s\n' "$out" | grep -c 'pi: warning: model-policy:' || true)
  if [[ -z $want ]]; then
    [[ $warnings -eq 0 ]] || fail "$desc: unexpected warning: $out"
  else
    [[ $out == *"pi: warning: model-policy: $want"* ]] ||
      fail "$desc: expected warning containing '$want', got: $out"
    [[ $warnings -eq 1 ]] || fail "$desc: expected exactly one warning, got $warnings: $out"
    [[ -f $log_file ]] || fail "$desc: no model-policy log was written"
    grep -qF "source=pi-launch $want" "$log_file" ||
      fail "$desc: log does not carry the warning: $(cat "$log_file" 2>/dev/null)"
  fi
}

wreset
expect_launch 'compliant bare launch' '' hello
[[ $(cat "$work/role") == firstmate ]] || fail 'compliant bare launch: role is not firstmate'

wreset
printf '%s' '{"defaultProvider":"openrouter","defaultModel":"deepseek-v4.1-flash-1214"}' >"$whome/.pi/agent/settings.json"
expect_launch 'bare launch on drifted settings' '~/.pi/agent/settings.json names openrouter/deepseek-v4.1-flash-1214, expected deepseek/deepseek-flash' hello

wreset
expect_launch 'compliant crew launch' '' --provider openrouter --model meta/muse-ember-1.1 hello
[[ $(cat "$work/role") == crew ]] || fail 'compliant crew launch: role is not crew'
[[ $(cat "$work/injected-crew") == injected-value ]] || fail 'compliant crew launch: crew key not injected'

wreset
expect_launch 'crew launch on the stale pair' 'openrouter/deepseek-v4.1-flash-1214 is not the crew model in the model policy (expected: openrouter/meta/muse-ember-1.1, deepseek/deepseek-flash-mini)' --provider openrouter --model deepseek-v4.1-flash-1214 hello

wreset
expect_launch 'crew launch as provider/model' 'kimi/kimi-k2 is not the crew model in the model policy' --model kimi/kimi-k2 hello

wreset
expect_launch 'crew launch naming only another provider' 'provider kimi is not a provider in the crew model policy' --provider kimi hello

# Without the checker linked, the wrapper's fallback judges only the
# provider-wide rule, against the exact pair the dispatch pin names.
wreset
rm "$whome/.local/bin/model-policy-check"
expect_launch 'no-checker crew launch on the exact dispatch pair' '' --provider openrouter --model meta/muse-ember-1.1 hello
wreset
expect_launch 'no-checker crew launch on the stale pair' 'openrouter/deepseek-v4.1-flash-1214 is not allowed: OpenRouter may only run the crew model named in the model policy' --provider openrouter --model deepseek-v4.1-flash-1214 hello
wreset
expect_launch 'no-checker crew launch on the older ember id' 'openrouter/meta/muse-ember is not allowed: OpenRouter may only run the crew model named in the model policy' --provider openrouter --model meta/muse-ember hello

# --- the pi extension, through its factory ------------------------------------
node_bin=''
for candidate in "$(command -v node || true)" "$HOME/.nix-profile/bin/node" "/etc/profiles/per-user/${USER:-}/bin/node"; do
  if [[ -n $candidate && -x $candidate ]]; then
    node_bin=$candidate
    break
  fi
done
[[ -n $node_bin ]] || fail 'no node found to drive the extension checks (install nodejs_24 or run via nix develop)'

cat >"$work/driver.mjs" <<'DRIVER'
import { appendFileSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const ext = await import(pathToFileURL(process.env.EXT_PATH).href);
const { violationsForActive, violationsForFiles } = ext;

const policy = {
  firstmate: { provider: "deepseek", model: "deepseek-flash" },
  supervision: { provider: "deepseek", model: "deepseek-flash-mini" },
  crew: { provider: "openrouter", model: "meta/muse-ember-1.1" },
  settings: { provider: "deepseek", model: "deepseek-flash" },
  dispatch: { provider: "openrouter", model: "meta/muse-ember-1.1" },
  supervisionFile: { provider: "deepseek", model: "deepseek-flash-mini" },
};
const lt = String.fromCharCode(60);
const gt = String.fromCharCode(62);
const placeholder = { firstmate: { provider: `${lt}provider${gt}`, model: `${lt}model${gt}` } };

let failures = 0;
const eq = (actual, expected, desc) => {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    failures += 1;
    console.error(`FAIL ${desc}\n  actual:   ${JSON.stringify(actual)}\n  expected: ${JSON.stringify(expected)}`);
  }
};

eq(violationsForActive(policy, "deepseek", "deepseek-flash", undefined), [], "union firstmate");
eq(violationsForActive(policy, "openrouter", "meta/muse-ember-1.1", undefined), [], "union crew");
eq(violationsForActive(policy, "openrouter", "meta/muse-ember-2.0", undefined), ["openrouter/meta/muse-ember-2.0 is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)"], "a later ember version is not the crew pair");
eq(violationsForActive(policy, "openrouter", "meta/muse-ember-1.1:free", undefined), [], "the free-tier slug of the crew pair");
eq(violationsForActive(policy, "openrouter", "meta/muse-ember-1.1:batch", undefined), ["openrouter/meta/muse-ember-1.1:batch is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)"], "a batch-routing variant is not the crew pair");
eq(
  violationsForActive(policy, "openrouter", "deepseek-v4.1-flash-1214", undefined),
  ["openrouter/deepseek-v4.1-flash-1214 is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)"],
  "stale resumed pair",
);
eq(
  violationsForActive(policy, "kimi", "kimi-k2", undefined),
  ["kimi/kimi-k2 is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)"],
  "fallback pair",
);
eq(
  violationsForActive(policy, "openrouter", "meta/muse-ember-1.1", "firstmate"),
  ["openrouter/meta/muse-ember-1.1 is not the firstmate model in the model policy (expected: deepseek/deepseek-flash, deepseek/deepseek-flash-mini)"],
  "firstmate role on crew model (a /model switch)",
);
eq(
  violationsForActive(policy, "deepseek", "deepseek-flash", "crew"),
  ["deepseek/deepseek-flash is not the crew model in the model policy (expected: openrouter/meta/muse-ember-1.1, deepseek/deepseek-flash-mini)"],
  "crew role on firstmate model (Ctrl+P)",
);
eq(violationsForActive(policy, "deepseek", "deepseek-flash-mini", "crew"), [], "crew role on supervision");
eq(
  violationsForActive(policy, "kimi", "", undefined),
  ["provider kimi is not a provider in the policy model policy (allowed pairs: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)"],
  "provider only",
);
eq(
  violationsForActive(policy, "openrouter", "", undefined),
  ["openrouter launched without an explicit model; OpenRouter may only run the crew model named in the model policy"],
  "openrouter provider only",
);
eq(violationsForActive(policy, "", "meta/muse-ember-1.1", undefined), [], "bare ember model");
eq(
  violationsForActive(null, "openrouter", "deepseek-v4.1-flash-1214", undefined),
  ["openrouter/deepseek-v4.1-flash-1214 is not allowed: OpenRouter may only run the crew model named in the model policy"],
  "no policy still judges openrouter",
);
eq(violationsForActive(null, "kimi", "kimi-k2", undefined), [], "no policy passes other providers");
eq(violationsForActive(placeholder, "deepseek", "deepseek-flash", undefined), [], "placeholder policy passes");

const goodFiles = {
  settings: '{"defaultProvider":"deepseek","defaultModel":"deepseek-flash"}',
  dispatch: '{"default":[{"provider":"openrouter","model":"meta/muse-ember-1.1"}]}',
  supervision: "deepseek/deepseek-flash-mini\n",
};
eq(violationsForFiles(policy, goodFiles), [], "compliant files");
eq(
  violationsForFiles(policy, { ...goodFiles, settings: '{"defaultProvider":"openrouter","defaultModel":"deepseek-v4.1-flash-1214"}' }),
  ["~/.pi/agent/settings.json names openrouter/deepseek-v4.1-flash-1214, expected deepseek/deepseek-flash"],
  "drifted settings",
);
eq(
  violationsForFiles(policy, { ...goodFiles, dispatch: undefined }),
  ["~/firstmate/config/crew-dispatch.json is missing, expected it to name openrouter/meta/muse-ember-1.1"],
  "missing dispatch",
);
eq(
  violationsForFiles(policy, { ...goodFiles, supervision: "openrouter/deepseek-v4.1-flash-1214\n" }),
  ["~/firstmate/config/supervision-branch-model names openrouter/deepseek-v4.1-flash-1214, expected deepseek/deepseek-flash-mini"],
  "drifted supervision pin",
);
eq(violationsForFiles(null, goodFiles), [], "no policy judges no files");

// Factory wiring: session_start (a resumed stale session) and model_select
// (/model switch) warn through ctx.ui.notify and the log file.
const homeDir = process.env.DRIVER_HOME;
mkdirSync(join(homeDir, ".config/agentic-dev-env"), { recursive: true });
mkdirSync(join(homeDir, ".pi/agent"), { recursive: true });
mkdirSync(join(homeDir, "firstmate/config"), { recursive: true });
writeFileSync(join(homeDir, ".config/agentic-dev-env", "model-policy.json"), JSON.stringify(policy));
writeFileSync(join(homeDir, ".pi/agent", "settings.json"), goodFiles.settings);
writeFileSync(join(homeDir, "firstmate/config", "crew-dispatch.json"), goodFiles.dispatch);
writeFileSync(join(homeDir, "firstmate/config", "supervision-branch-model"), goodFiles.supervision);
process.env.HOME = homeDir;
delete process.env.XDG_CONFIG_HOME;
delete process.env.XDG_STATE_HOME;
delete process.env.ADE_PI_ROLE;
process.env.ADE_MODEL_POLICY_NOTIFY = "1";

const handlers = {};
const notifications = [];
const pi = {
  on: (name, fn) => { handlers[name] = fn; },
  exec: async () => ({}),
};
ext.default(pi);
const ctx = {
  model: { provider: "openrouter", id: "deepseek-v4.1-flash-1214" },
  ui: { notify: (msg, level) => notifications.push([msg, level]) },
  sessionManager: { getSessionFile: () => null },
};
await handlers.session_start({}, ctx);
eq(notifications, [["model-policy: openrouter/deepseek-v4.1-flash-1214 is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)", "warning"]], "session_start warns on a resumed stale model");
const logText = readFileSync(join(homeDir, ".local/state/agentic-dev-env/model-policy.log"), "utf8");
if (!logText.includes("source=session_start session=ephemeral openrouter/deepseek-v4.1-flash-1214 is not in the model policy")) {
  failures += 1;
  console.error(`FAIL session_start log line\n  log: ${JSON.stringify(logText)}`);
}
notifications.length = 0;
await handlers.model_select({ model: { provider: "kimi", id: "kimi-k2" } }, ctx);
eq(notifications, [["model-policy: kimi/kimi-k2 is not in the model policy (allowed: deepseek/deepseek-flash, deepseek/deepseek-flash-mini, openrouter/meta/muse-ember-1.1)", "warning"]], "model_select warns on a switch");
appendFileSync(join(homeDir, "marker"), "driver done\n");

if (failures > 0) process.exit(1);
DRIVER

if ! EXT_PATH="$extension" DRIVER_HOME="$work/driver-home" "$node_bin" "$work/driver.mjs"; then
  fail 'extension driver failed'
fi

printf 'model-policy.test: ok\n'
