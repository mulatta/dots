// Ported from aldoborrero/agent-kit.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
  pi.registerCommand("btw", {
    description:
      "Ask a quick side question (ephemeral, no tools, doesn't pollute context)",
    handler: async (args, ctx) => {
      const question = args.trim();
      if (!question) {
        ctx.ui.notify("Usage: /btw <question>", "error");
        return;
      }

      pi.sendMessage(
        {
          customType: "btw",
          content:
            `[BTW — side question, answer briefly without using any tools]\n\n${question}`,
          display: true,
        },
        { triggerTurn: true },
      );
    },
  });

  pi.on("context", async (event) => {
    const drop = new Set<number>();
    const msgs = event.messages as Array<{
      customType?: string;
      role?: string;
    }>;
    for (let i = 0; i < msgs.length; i++) {
      if (msgs[i].customType !== "btw") continue;
      // The API rejects a conversation that ends on an assistant message.
      if (i === msgs.length - 1) continue;
      drop.add(i);
      if (msgs[i + 1]?.role === "assistant") drop.add(i + 1);
    }
    return { messages: event.messages.filter((_, i) => !drop.has(i)) };
  });
}
