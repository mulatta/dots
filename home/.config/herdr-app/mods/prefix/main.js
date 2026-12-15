import { View, div } from "gpui-kit";
import { nextCommand, focused, panes, spaces, terminals, agents, run, hc, openOverlay } from "herdr";

const LABEL = "prefix.popup";
const ADOPT_POLL = 50;
const ADOPT_TIMEOUT = 5000;
const POPUPS = {
  scratch: { argv: ["sh", "-c", 'exec "${SHELL:-sh}"'] },
  tuicr: {
    // tuicr -w fails at startup on a clean tree; the fallback opens the commit selector.
    argv: ["sh", "-c", "tuicr --no-update-check -w || tuicr --no-update-check"],
    agentArgv: (agent) => [
      "sh",
      "-c",
      'out=$(tuicr --no-update-check -w --stdout || tuicr --no-update-check --stdout) && [ -n "$out" ] && exec hc send "$1" "$out"',
      "sh",
      agent,
    ],
  },
};

export default class Prefix extends View {
  init(_props, cx) {
    cx.spawn(async (cx) => {
      for (;;) {
        const command = await nextCommand();
        try {
          if (command.startsWith("go-")) this.go(command.slice(3), cx);
          else if (command === "worktree") this.worktree();
          else if (command in POPUPS) await this.popup(command, cx);
        } catch (e) {
          console.log(`prefix ${command}: ${e.message ?? e}`);
        }
      }
    });
  }

  go(direction, cx) {
    const from = panes().find((p) => p.focused);
    const tab = spaces().find((s) => s.active)?.tabs.find((t) => t.active);
    if (!from || (!from.zoomed && !tab?.zoomed)) return run("pane.go", { direction });
    // pane.go has no neighbor in a zoomed tab, and each step must land before the next is sent.
    run("pane.zoom", { pane: from.pane });
    this.until(cx, () => !panes().some((p) => p.zoomed), (cx) => {
      run("pane.go", { direction });
      this.until(cx, () => focused()?.pane !== from.pane, () => run("pane.zoom", { pane: focused()?.pane ?? from.pane }), 6);
    });
  }

  worktree() {
    const space = spaces().find((s) => s.active);
    if (!space) return;
    // mod.open cannot pass props to the worktree dialog.
    openOverlay({ mod: "worktree", kind: "dialog", width: 460, height: 280, props: { space: space.id, folder: focused()?.cwd, action: "new" } });
  }

  until(cx, ready, then, frames = 12) {
    if (ready() || frames <= 0) return then(cx);
    cx.timer.after(16, (cx) => this.until(cx, ready, then, frames - 1));
  }

  async popup(name, cx) {
    const spec = POPUPS[name];
    const here = focused();
    if (!here?.terminal) return;
    const all = terminals();
    const mine = (t) => t.state === "live" && t.labels?.[LABEL] === name;
    if (all.some((t) => t.address === here.terminal && mine(t))) return run("overlay.close", {});
    const open = all.find((t) => mine(t) && t.parent === here.terminal);
    if (open) return run("terminal.peek", { terminal: open.address });
    const on = spaces().find((s) => s.active)?.machine ?? null;
    // The core takes the parent's id on its own machine, without the machine prefix.
    const parent = on && here.terminal.startsWith(`${on}/`) ? here.terminal.slice(on.length + 1) : here.terminal;
    const args = ["run", "--bg", "--no-notify", "--rm", "--json", "--parent", parent, "--label", `${LABEL}=${name}`];
    if (on) args.push("--on", on);
    if (here.cwd) args.push("--cwd", here.cwd);
    const agent = agents().some((a) => a.address === here.terminal);
    const argv = agent && spec.agentArgv ? spec.agentArgv(parent) : spec.argv;
    const r = await hc([...args, "--", ...argv]);
    if (r.code !== 0) throw new Error(r.stderr || r.stdout);
    const address = JSON.parse(r.stdout).address;
    // Peek fails until the terminal listing has the child, which can take seconds.
    for (let waited = 0; waited < ADOPT_TIMEOUT && !terminals().some((t) => t.address === address); waited += ADOPT_POLL) {
      await cx.sleep(ADOPT_POLL);
    }
    run("terminal.peek", { terminal: address });
  }

  render() {
    return div().size_0();
  }
}
