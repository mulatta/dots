import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

PATTERN = "{repo}/*"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", required=True)
    parser.add_argument("--rules", required=True)
    args = parser.parse_args()
    with open(args.rules) as f:
        wanted: dict[str, str] = json.load(f)
    headers = {"Content-Type": "application/json"}
    token_file = os.environ.get("AGENTSVIEW_TOKEN_FILE")
    if token_file:
        with open(token_file) as f:
            headers["Authorization"] = f"Bearer {f.read().strip()}"
    base = f"{args.url}/api/v1/settings/worktree-mappings"

    def call(method: str, path: str = "", body: object = None):
        data = None if body is None else json.dumps(body).encode()
        request = urllib.request.Request(base + path, data, headers, method=method)
        with urllib.request.urlopen(request, timeout=60) as response:
            payload = response.read()
        return json.loads(payload) if payload else None

    def listing(machine: str):
        return call("GET", "?" + urllib.parse.urlencode({"machine": machine}))

    for _ in range(120):
        try:
            first = call("GET")
            break
        except (urllib.error.URLError, ConnectionError):
            time.sleep(1)
    else:
        sys.exit("agentsview did not answer")

    machines = set(first["machines"]) | {first["local_machine"]} | set(wanted)
    for machine in sorted(machines):
        prefix = wanted.get(machine)
        kept = None
        changed = False
        for mapping in listing(machine)["mappings"]:
            matches = (
                prefix is not None
                and mapping["path_prefix"].rstrip("/") == prefix.rstrip("/")
                and mapping["layout"] == "pattern"
                and mapping["pattern"] == PATTERN
                and mapping["enabled"]
            )
            if matches and kept is None:
                kept = mapping
                continue
            call("DELETE", f"/{mapping['id']}")
            print(f"{machine}: removed {mapping['path_prefix']}")
            changed = True
        if prefix is not None and kept is None:
            call(
                "POST",
                body={
                    "machine": machine,
                    "path_prefix": prefix,
                    "pattern": PATTERN,
                    "enabled": True,
                },
            )
            print(f"{machine}: added {prefix} {PATTERN}")
            changed = True
        if changed:
            result = call("POST", "/apply", {"machine": machine})
            print(f"{machine}: {result['updated_sessions']} sessions updated")


if __name__ == "__main__":
    main()
