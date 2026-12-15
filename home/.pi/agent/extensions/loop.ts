// Based on aldoborrero/agent-kit (extensions/loop).
import type {
  ExtensionAPI,
  ExtensionContext,
} from "@earendil-works/pi-coding-agent";
import { Type } from "@sinclair/typebox";

interface LoopTask {
  id: string;
  prompt: string;
  intervalMs: number;
  humanLabel: string;
  createdAt: number;
  expiresAt: number;
  fireCount: number;
  nextFireAt: number;
  jitterMs: number;
}

const MAX_TASKS = 50;
const EXPIRY_DAYS = 7;
const CHECK_INTERVAL_MS = 1000;
const MIN_INTERVAL_MS = 60_000;

function generateId(): string {
  return Math.random().toString(36).slice(2, 10);
}

function computeJitterMs(id: string, intervalMs: number): number {
  let h = 0;
  for (let i = 0; i < id.length; i++) {
    h = ((h << 5) - h + id.charCodeAt(i)) | 0;
  }
  const seed = Math.abs(h) / 2147483647;
  return Math.floor(seed * Math.min(intervalMs * 0.1, 15 * 60_000));
}

interface Parsed {
  intervalMs: number;
  humanLabel: string;
  prompt: string;
  clamped?: string;
}

const UNIT_MS: Record<string, number> = {
  s: 1_000,
  m: 60_000,
  h: 3_600_000,
  d: 86_400_000,
};

function normalizeUnit(u: string): string {
  const x = u.toLowerCase();
  if (x.startsWith("s")) return "s";
  if (x.startsWith("m")) return "m";
  if (x.startsWith("h")) return "h";
  if (x.startsWith("d")) return "d";
  return "m";
}

function labelFor(ms: number): string {
  if (ms % 86_400_000 === 0) return `every ${ms / 86_400_000}d`;
  if (ms % 3_600_000 === 0) return `every ${ms / 3_600_000}h`;
  if (ms % 60_000 === 0) return `every ${ms / 60_000}m`;
  return `every ${Math.round(ms / 1000)}s`;
}

function parseInput(input: string): Parsed | null {
  const s = input.trim();
  if (!s) return null;

  let n: number | undefined;
  let unit: string | undefined;
  let prompt: string | undefined;

  const lead = s.match(/^(\d+)\s*(s|m|h|d)\s+(.+)$/i);
  if (lead?.[3].trim()) {
    n = parseInt(lead[1], 10);
    unit = lead[2];
    prompt = lead[3].trim();
  } else {
    const trail = s.match(
      /^(.+?)\s+every\s+(\d+)\s*(s|sec|seconds?|m|min|minutes?|h|hr|hours?|d|days?)\s*$/i,
    );
    if (trail?.[1].trim()) {
      n = parseInt(trail[2], 10);
      unit = trail[3];
      prompt = trail[1].trim();
    }
  }

  if (n === undefined || !unit || !prompt) {
    return {
      intervalMs: 10 * 60_000,
      humanLabel: "every 10m",
      prompt: s,
    };
  }

  const raw = n * UNIT_MS[normalizeUnit(unit)];
  const intervalMs = Math.max(raw, MIN_INTERVAL_MS);
  return {
    intervalMs,
    humanLabel: labelFor(intervalMs),
    prompt,
    clamped: raw < MIN_INTERVAL_MS
      ? `Clamped ${n}${normalizeUnit(unit)} up to 1m (minimum interval)`
      : undefined,
  };
}

function formatRelative(ms: number): string {
  if (ms <= 0) return "now";
  if (ms < 60_000) return `${Math.round(ms / 1000)}s`;
  if (ms < 3_600_000) return `${Math.round(ms / 60_000)}m`;
  if (ms < 86_400_000) return `${Math.round(ms / 3_600_000)}h`;
  return `${Math.round(ms / 86_400_000)}d`;
}

export default function (pi: ExtensionAPI) {
  const tasks = new Map<string, LoopTask>();
  let timer: ReturnType<typeof setInterval> | null = null;
  let busy = false;
  let ctxRef: ExtensionContext | null = null;

  function updateStatus() {
    if (!ctxRef?.hasUI) return;
    ctxRef.ui.setStatus(
      "loop",
      tasks.size === 0
        ? undefined
        : ctxRef.ui.theme.fg("success", `loop:${tasks.size}`),
    );
  }

  function fireDue() {
    if (busy || !ctxRef) return;
    const now = Date.now();
    const drop: string[] = [];

    for (const [id, t] of tasks) {
      if (now >= t.expiresAt) {
        drop.push(id);
        if (ctxRef.hasUI) {
          ctxRef.ui.notify(
            `loop task ${id} expired (${EXPIRY_DAYS}d limit)`,
            "info",
          );
        }
        continue;
      }
      if (now >= t.nextFireAt) {
        t.fireCount++;
        t.nextFireAt = now + t.intervalMs + t.jitterMs;

        pi.sendMessage(
          {
            customType: "loop",
            content: `[loop ${t.id} — ${t.humanLabel}]\n\n${t.prompt}`,
            display: true,
          },
          { triggerTurn: true },
        );
        updateStatus();
        return;
      }
    }
    for (const id of drop) tasks.delete(id);
    if (drop.length) updateStatus();
  }

  const start = () => {
    if (!timer) timer = setInterval(fireDue, CHECK_INTERVAL_MS);
  };
  const stop = () => {
    if (timer) {
      clearInterval(timer);
      timer = null;
    }
  };

  function schedule(p: Parsed): LoopTask {
    const id = generateId();
    const now = Date.now();
    const jitter = computeJitterMs(id, p.intervalMs);
    const t: LoopTask = {
      id,
      prompt: p.prompt,
      intervalMs: p.intervalMs,
      humanLabel: p.humanLabel,
      createdAt: now,
      expiresAt: now + EXPIRY_DAYS * 86_400_000,
      fireCount: 0,
      nextFireAt: now + p.intervalMs + jitter,
      jitterMs: jitter,
    };
    tasks.set(id, t);
    start();
    updateStatus();
    return t;
  }

  function remove(id: string): boolean {
    const removed = tasks.delete(id);
    if (removed) updateStatus();
    if (tasks.size === 0) stop();
    return removed;
  }

  pi.on("agent_start", async () => {
    busy = true;
  });
  pi.on("agent_end", async (_ev, ctx) => {
    // pi keeps isStreaming true until every agent_end listener settles.
    busy = false;
    ctxRef = ctx;
  });
  pi.on("session_start", async (_ev, ctx) => {
    ctxRef = ctx;
    start();
  });
  pi.on("session_shutdown", async () => {
    stop();
    tasks.clear();
  });

  pi.registerCommand("loop", {
    description:
      "Schedule recurring prompts (/loop 5m <prompt> | list | delete <id> | clear)",
    getArgumentCompletions: (prefix) => {
      const del = prefix.match(/^(delete|rm|stop)\s+(\S*)$/);
      if (del) {
        return Array.from(tasks.values())
          .filter((t) => t.id.startsWith(del[2]))
          .map((t) => {
            const p = t.prompt.replace(/\s+/g, " ");
            return {
              value: `${del[1]} ${t.id}`,
              label: t.id,
              description: `${t.humanLabel} — ${
                p.length > 60 ? p.slice(0, 57) + "…" : p
              }`,
            };
          });
      }
      if (/\s/.test(prefix)) return null;
      return [
        { value: "list", label: "list", description: "show scheduled tasks" },
        {
          value: "delete ",
          label: "delete <id>",
          description: "cancel a task",
        },
        { value: "clear", label: "clear", description: "delete all tasks" },
        {
          value: "5m ",
          label: "5m <prompt>",
          description: "run every 5 minutes",
        },
        {
          value: "30m ",
          label: "30m <prompt>",
          description: "run every 30 minutes",
        },
        { value: "1h ", label: "1h <prompt>", description: "run hourly" },
      ].filter((o) => !prefix || o.value.startsWith(prefix));
    },
    handler: async (args, ctx) => {
      ctxRef = ctx;
      const s = args.trim();

      if (!s) {
        if (tasks.size === 0) {
          ctx.ui.notify(
            "No scheduled tasks.\n\n" +
              "  /loop 5m check deploy   — schedule\n" +
              "  /loop list              — show all\n" +
              "  /loop delete <id>       — cancel",
            "info",
          );
        } else showList(ctx);
        return;
      }

      if (s === "list" || s === "ls") {
        showList(ctx);
        return;
      }

      const del = s.match(/^(?:delete|rm|stop)\s+(\S+)/);
      if (del) {
        if (remove(del[1])) {
          ctx.ui.notify(`Task ${del[1]} deleted`, "info");
        } else {
          ctx.ui.notify(`Task ${del[1]} not found`, "error");
        }
        return;
      }

      if (s === "clear" || s === "clear all") {
        const n = tasks.size;
        tasks.clear();
        stop();
        updateStatus();
        ctx.ui.notify(`Deleted ${n} task(s)`, "info");
        return;
      }

      if (tasks.size >= MAX_TASKS) {
        ctx.ui.notify(`Max ${MAX_TASKS} tasks. /loop clear first.`, "error");
        return;
      }

      const p = parseInput(s);
      if (!p?.prompt) {
        ctx.ui.notify("Usage: /loop [interval] <prompt>", "error");
        return;
      }

      const t = schedule(p);
      const { id } = t;
      const now = Date.now();

      let msg = `Scheduled ${id} (${p.humanLabel})\n` +
        `Next: in ${formatRelative(t.nextFireAt - now)}\n` +
        `Expires in ${EXPIRY_DAYS}d. /loop delete ${id} to cancel.`;
      if (p.clamped) msg = `${p.clamped}\n\n${msg}`;
      ctx.ui.notify(msg, "info");

      pi.sendMessage(
        {
          customType: "loop",
          content:
            `[loop ${id} — ${p.humanLabel} — initial run]\n\n${p.prompt}`,
          display: true,
        },
        { triggerTurn: true },
      );
    },
  });

  pi.registerTool({
    name: "loop",
    label: "Loop",
    description:
      "Run a prompt on a recurring interval, as `/loop <interval> <prompt>` " +
      "does in Claude Code. Use when a playbook or the user says to arm " +
      "`/loop`, to poll for status, or to repeat a task on a schedule. " +
      "A prompt fires as a new turn once the agent is idle, never mid-turn. " +
      "Intervals below 1m are raised to 1m. Not for a one-off task.",
    parameters: Type.Object({
      action: Type.Union(
        [Type.Literal("start"), Type.Literal("list"), Type.Literal("stop")],
        { description: "start a loop, list loops, or stop one" },
      ),
      interval: Type.Optional(
        Type.String({ description: "for start: 90s, 5m, 1h, or 1d" }),
      ),
      prompt: Type.Optional(
        Type.String({ description: "for start: the prompt each tick sends" }),
      ),
      id: Type.Optional(
        Type.String({ description: "for stop: a loop id, or all" }),
      ),
    }),
    async execute(_toolCallId, params, _signal, _onUpdate, ctx) {
      ctxRef = ctx;
      const text = (body: string) => ({
        content: [{ type: "text" as const, text: body }],
      });
      if (params.action === "list") {
        if (tasks.size === 0) return text("No loops.");
        const now = Date.now();
        return text(
          Array.from(tasks.values())
            .map(
              (t) =>
                `${t.id} ${t.humanLabel}, next in ${
                  formatRelative(t.nextFireAt - now)
                }: ${t.prompt}`,
            )
            .join("\n"),
        );
      }
      if (params.action === "stop") {
        if (params.id === "all") {
          const ids = Array.from(tasks.keys());
          for (const id of ids) remove(id);
          return text(`Stopped ${ids.length} loop(s).`);
        }
        if (!params.id) throw new Error("stop needs an id, or all");
        if (!remove(params.id)) throw new Error(`No loop ${params.id}`);
        return text(`Stopped ${params.id}.`);
      }
      if (tasks.size >= MAX_TASKS) {
        throw new Error(`At most ${MAX_TASKS} loops run at once`);
      }
      const interval = params.interval?.trim() ?? "";
      if (!/^\d+\s*[smhd]$/i.test(interval) || !params.prompt?.trim()) {
        throw new Error("start needs an interval such as 5m and a prompt");
      }
      const p = parseInput(`${interval} ${params.prompt}`);
      if (!p) throw new Error("start needs an interval and a prompt");
      const t = schedule(p);
      const note = p.clamped ? ` ${p.clamped}` : "";
      return text(
        `Started ${t.id}, ${t.humanLabel}, first in ${
          formatRelative(t.nextFireAt - Date.now())
        }.${note} Stop it with action stop and id ${t.id}.`,
      );
    },
  });

  function showList(ctx: ExtensionContext) {
    if (tasks.size === 0) {
      ctx.ui.notify("No scheduled tasks", "info");
      return;
    }
    const now = Date.now();
    const lines = Array.from(tasks.values()).map(
      (t) =>
        `${t.id}  ${t.humanLabel.padEnd(10)} fired ${
          String(t.fireCount).padStart(3)
        }x  next in ${formatRelative(t.nextFireAt - now)}\n  ${t.prompt}`,
    );
    ctx.ui.notify(
      `Scheduled tasks (${tasks.size}):\n\n${lines.join("\n\n")}`,
      "info",
    );
  }
}
