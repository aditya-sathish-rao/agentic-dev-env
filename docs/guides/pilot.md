# Pi first, Firstmate on demand

Set `pilot.enable = true;` in the private `personal.nix` or per-host overlay, then rebuild the selected machine. The guest needs its own existing apply step after rebuilding. Open a fresh terminal. Existing `mate` sessions keep their previous settings.

Run `pilot` inside the project you intend to work on. It uses the current account, working directory and permissions. On macOS that is direct host access. Use the guest for isolated work. Run `mate` for the usual fleet interface. Pilot does not move a host process into the VM.

- `/auto [task]` Restore low effort and let Pi choose direct work or a handoff.
- `/direct [task]` Stay in this checkout and disable the handoff tool.
- `/plan [task]` Restrict model tools to read, grep, find and ls.
- `/deep [task]` Use high effort until changed. Keep the current routing mode.
- `/delegate task` Prepare a one-worker brief without an extra planning turn.
- `/parallel task` Ask Firstmate to split independent work only.
- `/pilot-stats` Show this Pi process's token totals and latest run timing.

A handoff ends the local Pi session and displays the brief for review. Accept to start an interactive Firstmate session in the same terminal. Declining returns to the shell. The brief includes the source path. It excludes the conversation and working tree unless you put that information in the brief. Verify the project and base revision, especially for uncommitted work. Firstmate handles isolation, fleet locks, approvals and delivery. Run `pi --resume` in the source project to revisit the local conversation.

## Compare runs

Use the same task and starting revision. Try direct Pi via `pilot`, one worker via `/delegate`, then independent deliverables via `/parallel`. Time the full request through verified delivery separately. Record the first tool time, input, cached input and output with `/pilot-stats` in each session. Counters reset on reload. Missing provider cache readings appear as zero. Compare several cold and warm runs and verify the answers.

RTK is supplied by the pinned Nixpkgs. Pi gets a short instruction to use it for verbose Git output. Check `rtk gain` for actual use. No shell alias rewrites scripts or alters Firstmate's Git commands. DeepSeek handles prefix caching automatically. Pilot adds no local response cache.

To roll back, restore your previous private configuration, rebuild and restart the sessions. Run `node --test tests/pilot.test.mjs` with Node 24 for the mocked Pi tests.
