// pi sets process.title to "pi" once at startup, so every instance looks alike in ps.

import { execFile } from "node:child_process";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

function git(args: string[], cwd: string): Promise<string | null> {
  return new Promise((resolve) => {
    execFile("git", args, { cwd, timeout: 2000 }, (err, stdout) => {
      resolve(err ? null : stdout.trim());
    });
  });
}

export default function procTitle(pi: ExtensionAPI) {
  pi.on("session_start", async (_event, ctx) => {
    const branch = await git(["branch", "--show-current"], ctx.cwd);
    if (branch === null) return;
    const label = branch ||
      (await git(["rev-parse", "--short", "HEAD"], ctx.cwd).then((s) =>
        s ? `@${s}` : null
      ));
    if (label) process.title = `pi [${label}]`;
  });
}
