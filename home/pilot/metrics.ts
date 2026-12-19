import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Session-local counters only. Never retain prompts, tool output or request headers.
export default function (pi: ExtensionAPI) {
  let calls = 0, cached = 0, input = 0, output = 0, tools = 0;
  let start = 0, elapsed = 0, firstTool: number | undefined;
  pi.on("session_start", () => {
    calls = cached = input = output = tools = start = elapsed = 0;
    firstTool = undefined;
  });
  pi.on("before_agent_start", (event) => ({
    systemPrompt: event.systemPrompt +
      "\nFor verbose human-readable Git output prefer rtk git status, rtk git diff or rtk git log. " +
      "Keep raw Git for scripts, exact patches, verification and missing details.",
  }));
  pi.on("agent_start", () => {
    start = performance.now();
    firstTool = undefined;
  });
  pi.on("tool_call", () => {
    tools++;
    firstTool ??= Math.round(performance.now() - start);
  });
  pi.on("message_end", ({ message }) => {
    if (message.role !== "assistant") return;
    calls++;
    const u = message.usage;
    cached += u.cacheRead;
    input += u.input + u.cacheRead + u.cacheWrite;
    output += u.output;
  });
  pi.on("agent_end", () => {
    elapsed = Math.round(performance.now() - start);
  });
  pi.registerCommand("pilot-stats", {
    description: "Show local Pi usage and last run timing",
    handler: async (_, ctx) => {
      const ratio = input ? (100 * cached / input).toFixed(1) + "%" : "n/a";
      ctx.ui.notify([
        "Since load: " + calls + " assistant messages, " + tools + " tool attempts",
        "Tokens: " + input + " input, " + cached + " cached (" + ratio + "), " + output + " output",
        "Last run: " + elapsed + " ms, first tool: " + (firstTool == null ? "none" : firstTool + " ms"),
      ].join("\n"), "info");
    },
  });
}
