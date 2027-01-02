import { definePlugin } from "@capy/plugin-sdk";
import { ensurePeriodicHeartbeat, reportHeartbeat, stopPeriodicHeartbeat } from "./lib";

export default definePlugin({
  name: "capy-hackatime",
  hooks: {
    sessionStart: [
      {
        id: "hackatime-session-start",
        description: "Send a Hackatime heartbeat when a Capy run starts",
        timeoutSeconds: 15,
        async run(_event, ctx) {
          await reportHeartbeat({}, ctx);
          await ensurePeriodicHeartbeat(ctx, false);
        },
      },
    ],
    userPrompt: [
      {
        id: "hackatime-user-prompt",
        description: "Send a Hackatime heartbeat when a person prompts Capy",
        timeoutSeconds: 15,
        async run(_event, ctx) {
          await reportHeartbeat({}, ctx);
          await ensurePeriodicHeartbeat(ctx, false);
        },
      },
    ],
    beforeTool: [
      {
        id: "hackatime-before-tool",
        description: "Send a Hackatime heartbeat before Capy uses a tool",
        match: ["bash", "edit", "write", "apply_patch", "read", "pr.create", "pr.edit"],
        timeoutSeconds: 15,
        async run(event, ctx) {
          await reportHeartbeat(event, ctx);
          await ensurePeriodicHeartbeat(ctx, true);
        },
      },
    ],
    afterTool: [
      {
        id: "hackatime-after-tool",
        description: "Send a Hackatime heartbeat after Capy uses a tool",
        match: ["bash", "edit", "write", "apply_patch", "read", "pr.create", "pr.edit"],
        timeoutSeconds: 15,
        async run(event, ctx) {
          await reportHeartbeat(event, ctx);
          await ensurePeriodicHeartbeat(ctx, false);
        },
      },
    ],
    beforeCompact: [
      {
        id: "hackatime-before-compact",
        description: "Keep the periodic Hackatime heartbeat alive across compaction",
        timeoutSeconds: 15,
        async run(_event, ctx) {
          await ensurePeriodicHeartbeat(ctx, false);
        },
      },
    ],
    stop: [
      {
        id: "hackatime-stop",
        description: "Send a Hackatime heartbeat when Capy ends a turn",
        timeoutSeconds: 15,
        async run(_event, ctx) {
          await reportHeartbeat({}, ctx);
          stopPeriodicHeartbeat(ctx);
        },
      },
    ],
  },
});
