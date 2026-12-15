import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export type Exec = ExtensionAPI["exec"];

export async function git(
  exec: Exec,
  args: string[],
  timeout = 5000,
): Promise<string> {
  const r = await exec("git", args, { timeout });
  return r.code === 0 ? r.stdout.trim() : "";
}

export async function gitRequired(
  exec: Exec,
  args: string[],
  timeout = 5000,
): Promise<string> {
  const r = await exec("git", args, { timeout });
  if (r.code !== 0) {
    throw new Error(r.stderr.trim() || `git ${args[0] ?? "command"} failed`);
  }
  return r.stdout.trim();
}

export async function resolveCommit(exec: Exec, ref: string): Promise<string> {
  return gitRequired(exec, ["rev-parse", "--verify", `${ref}^{commit}`]);
}

export async function currentBranch(exec: Exec): Promise<string> {
  return git(exec, ["branch", "--show-current"]);
}

export async function remoteDefault(exec: Exec): Promise<string> {
  return git(exec, [
    "symbolic-ref",
    "--short",
    "refs/remotes/origin/HEAD",
  ]);
}

export async function localBase(exec: Exec): Promise<string> {
  const remote = await remoteDefault(exec);
  if (remote.startsWith("origin/")) {
    const local = remote.slice("origin/".length);
    if (await git(exec, ["rev-parse", "--verify", "-q", local])) return local;
  }

  for (const branch of ["main", "master"]) {
    if (await git(exec, ["rev-parse", "--verify", "-q", branch])) return branch;
  }
  return "main";
}

export async function prBase(exec: Exec): Promise<string> {
  const remote = await remoteDefault(exec);
  if (remote) return remote;

  for (const branch of ["origin/main", "origin/master"]) {
    if (await git(exec, ["rev-parse", "--verify", "-q", branch])) return branch;
  }
  return localBase(exec);
}

// pi loads every *.ts here as an extension and rejects one without a default factory.
export default function (_pi: ExtensionAPI) {}
