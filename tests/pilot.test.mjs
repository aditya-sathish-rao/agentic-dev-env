// node --test tests/pilot.test.mjs (Node 24). Pi provides TypeBox in production.
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { stripTypeScriptTypes } from "node:module";
import { test } from "node:test";

async function harness(t, name = "router") {
  const dir = mkdtempSync(join(tmpdir(), "pilot-"));
  process.env.ADE_PILOT_DIR = dir;
  t.after(() => {
    delete process.env.ADE_PILOT_DIR;
    rmSync(dir, { recursive: true, force: true });
  });
  const src = readFileSync(new URL("../home/pilot/" + name + ".ts", import.meta.url), "utf8");
  const js = stripTypeScriptTypes(src).replace('import { Type } from "typebox";',
    "const Type = {String: String, Boolean: Boolean, Object: Object};");
  const extension = await import("data:text/javascript," + encodeURIComponent(js));
  const state = { level: "low", stopped: false, brief: join(dir, "brief.txt") };
  const ctx = {
    cwd: "/work/a b", mode: "tui", isIdle: () => true, hasPendingMessages: () => false,
    shutdown() { state.stopped = true; },
    ui: { notify(text) { state.notice = text; } },
  };
  extension.default({
    registerCommand(k, command) { state[k] = (s = "") => command.handler(s, ctx); },
    registerTool(tool) { state.transfer = (args) => tool.execute("", args, null, null, ctx); },
    on(k, handler) { state[k] = handler; },
    sendUserMessage(s) { state.prompt = s; },
    getThinkingLevel: () => state.level,
    setThinkingLevel(s) { state.level = s; },
  });
  return state;
}

test("modes and review boundary", async (t) => {
  const p = await harness(t);
  await p.plan("trace the model");
  assert.equal(p.prompt, "trace the model");
  assert.equal(p.tool_call({toolName:"bash"}).block, true);
  assert.equal(p.tool_call({toolName:"read"}), undefined);
  await p.deep();
  assert.equal(p.level, "high");
  await p.direct();
  await assert.rejects(p.transfer({brief:"x"}), /auto/);
  await p.auto();
  assert.equal(p.level, "low");
  await p.transfer({brief:"Build A and B", parallel:true});
  assert.equal(p.stopped, true);
  assert.match(readFileSync(p.brief, "utf8"), /Split only independent.*\nBuild A and B/);
  assert.equal(statSync(p.brief).mode & 0o777, 0o600);
  assert.ok(p.tool_call({toolName:"edit"}).block);
  await assert.rejects(p.transfer({brief:"again"}));
});

test("explicit single handoff is verbatim and bypasses inference", async (t) => {
  const p = await harness(t);
  await p.delegate();
  assert.equal(p.stopped, false);
  await p.delegate("check $(false)\n--model something");
  assert.equal(p.prompt, undefined);
  assert.ok(readFileSync(p.brief, "utf8").endsWith("check $(false)\n--model something\n"));
});

test("Pi usage excludes cached tokens from input, count them once", async (t) => {
  const p = await harness(t, "metrics");
  p.agent_start();
  p.tool_call();
  p.message_end({message:{role:"user"}});
  p.message_end({message:{role:"assistant",usage:{input:20,cacheRead:80,cacheWrite:0,output:9}}});
  p.agent_end();
  await p["pilot-stats"]();
  assert.match(p.notice, /100 input, 80 cached \(80.0%\), 9 output/);
  p.session_start();
  await p["pilot-stats"]();
  assert.match(p.notice, /0 assistant messages/);
});

test("explicit parallel uses no router inference and direct mode never starts a fleet", async (t) => {
  const p = await harness(t);
  await p.direct("explain this");
  assert.match(p.before_agent_start({systemPrompt:"base"}).systemPrompt, /Never delegate/);
  assert.equal(p.prompt, "explain this");
  assert.equal(p.stopped, false);
  await p.parallel("docs and independent tests");
  assert.equal(p.prompt, "explain this");
  assert.match(readFileSync(p.brief, "utf8"), /Split only independent/);
});

test("several inference turns aggregate by tokens, not by percentage", async (t) => {
  const p = await harness(t, "metrics");
  p.agent_start();
  for (const [input, cacheRead] of [[10, 0], [0, 90]]) {
    p.message_end({message:{role:"assistant",usage:{input,cacheRead,cacheWrite:0,output:2}}});
  }
  p.agent_end();
  await p["pilot-stats"]();
  assert.match(p.notice, /100 input, 90 cached \(90.0%\), 4 output/);
  assert.match(p.notice, /first tool: none/);
});
