// Warn when this session's active model leaves the split model policy.
//
// Policy is data generated from personal.nix into
// ~/.config/agentic-dev-env/model-policy.json (see modules/home/home.nix):
// the first mate's model, the supervision pin, the crew model, and the
// values settings.json, crew-dispatch.json and the supervision pin file
// are expected to carry on this machine. One rule lives in code instead,
// because it is about a provider, not a role's values: no OpenRouter model
// runs unless the policy names that exact pair for a role (on this machine
// the crew pair is the one Muse Ember model, meta/muse-ember-1.1).
//
// Covers the ways a session ends up off-policy: launched with another
// model (session_start sees ctx.model), switched with /model or Ctrl+P
// (model_select), resumed on a previous model (session_start on resume),
// and drifted generated files (checked at session_start). Warnings go to
// the in-session notice, to ~/.local/state/agentic-dev-env/model-policy.log,
// and, on macOS, to a notification. This is a warning only: the session
// keeps running on whatever model it has.
//
// The pure checks below mirror home/.local/bin/model-policy-check, the
// same rules at the shell boundary; tests/model-policy.test.sh pins both
// to the same literal expectations. Set ADE_MODEL_POLICY_NOTIFY=0 to skip
// the macOS notification, ADE_MODEL_POLICY_FILE to read another policy.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { appendFileSync, mkdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

export interface PolicyPair {
  provider: string;
  model: string;
}

export interface ModelPolicy {
  firstmate?: PolicyPair;
  supervision?: PolicyPair;
  crew?: PolicyPair;
  settings?: PolicyPair;
  dispatch?: PolicyPair;
  supervisionFile?: PolicyPair;
}

const UNION_KEYS = ["firstmate", "supervision", "crew", "settings", "dispatch", "supervisionFile"];

function usable(pair) {
  if (!pair || typeof pair.provider !== "string" || typeof pair.model !== "string") return false;
  if (!pair.provider || !pair.model) return false;
  // A fresh clone's generic defaults still hold angle-bracket templates:
  // there is no configured policy to judge against yet.
  if (pair.provider.includes("<") || pair.model.includes("<")) return false;
  return true;
}

function pairText(pair) {
  return `${pair.provider}/${pair.model}`;
}

function allowedPairs(policy, keys) {
  const seen = new Set();
  const out = [];
  if (!policy) return out;
  for (const key of keys) {
    const pair = policy[key];
    if (!usable(pair)) continue;
    const text = pairText(pair);
    if (seen.has(text)) continue;
    seen.add(text);
    out.push(text);
  }
  return out;
}

function isAllowed(policy, provider, model, keys) {
  if (!policy) return false;
  for (const key of keys) {
    const pair = policy[key];
    if (usable(pair) && pair.provider === provider && pair.model === model) return true;
  }
  return false;
}

function roleKeys(role) {
  if (role === "firstmate") return ["settings", "firstmate", "supervision"];
  if (role === "crew") return ["crew", "supervision"];
  return UNION_KEYS;
}

// Violations for one active provider/model. Role is "firstmate", "crew",
// or undefined (judge against the whole policy). The wording matches
// model-policy-check exactly; the test pins both sides to it.
const OPENROUTER_HARD_RULE = (model) =>
  `openrouter/${model} is not allowed: OpenRouter may only run the crew model named in the model policy`;

export function violationsForActive(policy, provider, model, role) {
  const p = provider || "";
  const m = model || "";
  // OpenRouter reports the free tier of a model under a :free slug suffix
  // (live crew sessions run meta/muse-ember-1.1:free). That is the same
  // model id, not another model, so comparisons use the canonical id with
  // only that suffix stripped; messages keep the id as launched.
  const cm = m.endsWith(":free") ? m.slice(0, -":free".length) : m;
  if (!p && !m) return [];
  const keys = roleKeys(role);
  const allowed = allowedPairs(policy, keys);
  // The provider-wide rule, judged even with no policy file: an OpenRouter
  // model no usable policy entry names is a violation. With usable entries
  // the exact-pair checks below judge it instead (and name the pairs).
  if (p === "openrouter" && m && allowedPairs(policy, UNION_KEYS).length === 0) {
    return [OPENROUTER_HARD_RULE(m)];
  }
  if (p && !m) {
    if (p === "openrouter") {
      return ["openrouter launched without an explicit model; OpenRouter may only run the crew model named in the model policy"];
    }
    if (allowed.length === 0) return [];
    const policyProviders = allowed.map((text) => text.split("/")[0]);
    if (policyProviders.includes(p)) return [];
    return [`provider ${p} is not a provider in the ${role || "policy"} model policy (allowed pairs: ${allowed.join(", ")})`];
  }
  if (!p && m) {
    if (allowed.length === 0) return [];
    const policyModels = allowed.map((text) => text.slice(text.indexOf("/") + 1));
    if (policyModels.includes(cm)) return [];
    return [`${m} is not a model in the ${role || "policy"} policy (expected: ${allowed.join(", ")})`];
  }
  if (allowed.length === 0) {
    // No usable entry for this role's scope: only the provider-wide
    // OpenRouter rule can still judge the pair.
    return p === "openrouter" ? [OPENROUTER_HARD_RULE(m)] : [];
  }
  if (role === "crew") {
    if (isAllowed(policy, p, cm, keys)) return [];
    return [`${p}/${m} is not the crew model in the model policy (expected: ${allowed.join(", ")})`];
  }
  if (role === "firstmate") {
    if (isAllowed(policy, p, cm, keys)) return [];
    return [`${p}/${m} is not the firstmate model in the model policy (expected: ${allowed.join(", ")})`];
  }
  if (isAllowed(policy, p, cm, keys)) return [];
  const unionAllowed = allowedPairs(policy, ["firstmate", "supervision", "crew"]);
  return [`${p}/${m} is not in the model policy (allowed: ${unionAllowed.join(", ")})`];
}

function parseJson(text) {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

// Violations for the generated files as text (undefined means missing).
export function violationsForFiles(policy, files) {
  if (!policy) return [];
  const violations = [];
  const checkJsonPair = (label, text, expected, get) => {
    if (!usable(expected)) return;
    if (text === undefined) {
      violations.push(`${label} is missing, expected it to name ${pairText(expected)}`);
      return;
    }
    const data = parseJson(text);
    const got = data ? get(data) : null;
    const gp = got && typeof got.provider === "string" ? got.provider : "";
    const gm = got && typeof got.model === "string" ? got.model : "";
    if (gp !== expected.provider || gm !== expected.model) {
      violations.push(`${label} names ${gp || "none"}/${gm || "none"}, expected ${pairText(expected)}`);
    }
  };
  checkJsonPair("~/.pi/agent/settings.json", files.settings, policy.settings, (d) => ({
    provider: d.defaultProvider,
    model: d.defaultModel,
  }));
  checkJsonPair("~/firstmate/config/crew-dispatch.json", files.dispatch, policy.dispatch, (d) => {
    const profile = Array.isArray(d.default) ? d.default[0] : undefined;
    return profile ? { provider: profile.provider, model: profile.model } : null;
  });
  if (usable(policy.supervisionFile)) {
    const expected = pairText(policy.supervisionFile);
    if (files.supervision === undefined) {
      violations.push(`~/firstmate/config/supervision-branch-model is missing, expected it to name ${expected}`);
    } else {
      const got = files.supervision.replace(/\s+/g, "");
      if (got !== expected) {
        violations.push(`~/firstmate/config/supervision-branch-model names ${got || "empty"}, expected ${expected}`);
      }
    }
  }
  return violations;
}

function readPolicy() {
  const configHome = process.env.XDG_CONFIG_HOME || join(homedir(), ".config");
  const path = process.env.ADE_MODEL_POLICY_FILE || join(configHome, "agentic-dev-env", "model-policy.json");
  try {
    return parseJson(readFileSync(path, "utf8"));
  } catch {
    return null;
  }
}

function readFiles() {
  const read = (path) => {
    try {
      return readFileSync(path, "utf8");
    } catch {
      return undefined;
    }
  };
  const home = homedir();
  return {
    settings: read(join(home, ".pi", "agent", "settings.json")),
    dispatch: read(join(home, "firstmate", "config", "crew-dispatch.json")),
    supervision: read(join(home, "firstmate", "config", "supervision-branch-model")),
  };
}

function launchRole() {
  const role = process.env.ADE_PI_ROLE;
  return role === "firstmate" || role === "crew" ? role : undefined;
}

export default function (pi: ExtensionAPI) {
  const warned = new Set();

  const warn = (ctx, source, messages) => {
    for (const message of messages) {
      const key = `${source}:${message}`;
      if (warned.has(key)) continue;
      warned.add(key);
      try {
        ctx.ui.notify(`model-policy: ${message}`, "warning");
      } catch {
        // UI is best-effort; the log below is the durable surface.
      }
      try {
        const stateHome = process.env.XDG_STATE_HOME || join(homedir(), ".local", "state");
        const logDir = join(stateHome, "agentic-dev-env");
        mkdirSync(logDir, { recursive: true });
        let session = "ephemeral";
        try {
          session = ctx.sessionManager?.getSessionFile?.() || session;
        } catch {
          // Keep the fallback label.
        }
        appendFileSync(
          join(logDir, "model-policy.log"),
          `${new Date().toISOString()} pid=${process.pid} source=${source} session=${session} ${message}\n`,
        );
      } catch {
        // A warning must never break the session it is warning about.
      }
      if (process.platform === "darwin" && !process.env.ADE_MODEL_POLICY_NOTIFY) {
        const escaped = message.replace(/\\/g, "\\\\").replace(/"/g, '\\"');
        try {
          const result = pi.exec("osascript", ["-e", `display notification "${escaped}" with title "model policy warning"`], { timeout: 5000 });
          if (result && typeof result.catch === "function") result.catch(() => {});
        } catch {
          // Notification is best-effort.
        }
      }
    }
  };

  const check = (ctx, source, provider, model, includeFiles) => {
    try {
      const policy = readPolicy();
      const violations = [...violationsForActive(policy, provider, model, launchRole())];
      if (includeFiles) violations.push(...violationsForFiles(policy, readFiles()));
      if (violations.length > 0) warn(ctx, source, violations);
    } catch {
      // A warning must never break the session it is warning about.
    }
  };

  pi.on("session_start", (_event, ctx) => {
    const model = ctx.model;
    check(ctx, "session_start", model ? model.provider : "", model ? model.id : "", true);
  });

  pi.on("model_select", (event, ctx) => {
    check(ctx, "model_select", event.model.provider, event.model.id, false);
  });
}
