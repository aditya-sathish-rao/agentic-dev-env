import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { Type } from "typebox";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const policy = [
  "Work directly in this authorized workspace for focused requests. Inspect before escalating.",
  "For isolation, background work or PR delivery, use handoff with one worker.",
  "Choose parallel only for independently verifiable deliverables. Never start a fleet through bash.",
  "Include the goal, constraints, findings and verification in the brief. Exclude secrets.",
  "Workers do not inherit local edits. Flag any dependency on them. Stop after proposing handoff.",
].join(" ");

export default function (pi: ExtensionAPI) {
  const dir = process.env.ADE_PILOT_DIR;
  if (!dir) return;
  let mode = "auto";
  let pending = false;

  function transfer(ctx: ExtensionContext, route: string, brief: string) {
    if (!brief.trim() || pending || ctx.mode !== "tui" || ctx.hasPendingMessages()) {
      throw new Error("Provide a task in an idle interactive session with no pending handoff.");
    }
    const text = [
      "Source project: " + JSON.stringify(ctx.cwd),
      "Resolve the registered project before dispatch. Local edits are not transferred.",
      route === "parallel" ? "Split only independent deliverables." : "Assign one isolated worker.",
      brief.trim(),
    ].join("\n");
    writeFileSync(join(dir, "brief.txt"), text + "\n", { flag: "wx", mode: 0o600 });
    pending = true;
    ctx.shutdown();
  }

  pi.registerTool({
    name: "handoff",
    label: "Firstmate",
    description: "Propose a reviewed Firstmate handoff. Use only in auto mode.",
    parameters: Type.Object({ brief: Type.String(), parallel: Type.Boolean() }),
    async execute(_id, args, _signal, _update, ctx) {
      if (mode !== "auto") throw new Error("Handoffs require /auto.");
      transfer(ctx, args.parallel ? "parallel" : "delegate", args.brief);
      return { content: [{ type: "text", text: "Brief queued for review. Stop now." }], details: {} };
    },
  });

  pi.on("before_agent_start", (event) => ({
    systemPrompt: event.systemPrompt + "\n" + (mode === "auto" ? policy :
      mode === "plan" ? "Inspect and plan only. No changes or delegation." :
      "Work directly in this workspace. Never delegate."),
  }));

  pi.on("tool_call", (event) => {
    if (pending || (mode === "plan" && !["read", "grep", "find", "ls"].includes(event.toolName))) {
      return { block: true, reason: pending ? "Handoff pending. Stop." : "Read-only planning mode." };
    }
  });

  for (const command of ["auto", "direct", "plan", "deep", "delegate", "parallel"]) {
    pi.registerCommand(command, {
      description: "Pilot " + command + " [task]",
      async handler(args, ctx) {
        if (!ctx.isIdle() || pending) return ctx.ui.notify("Wait for the current turn.", "warning");
        if (command === "delegate" || command === "parallel") {
          if (!args.trim()) return ctx.ui.notify("Supply the task after the command.", "warning");
          return transfer(ctx, command, args);
        }
        if (command === "deep") pi.setThinkingLevel("high");
        else {
          mode = command;
          if (mode === "auto") pi.setThinkingLevel("low");
        }
        ctx.ui.notify("Pilot " + mode + " / " + pi.getThinkingLevel(), "info");
        if (args.trim()) pi.sendUserMessage(args.trim());
      },
    });
  }
}
