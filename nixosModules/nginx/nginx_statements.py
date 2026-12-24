import json
import re
import sys
from collections import Counter

QUERY = re.compile(
    r"\$(\{)?(request|request_uri|args|query_string|arg_\w+|http_referer)(?(1)\}|(?!\w))",
    re.ASCII | re.IGNORECASE,
)


def statements(configs, config, block, parents=()):
    for statement in block:
        yield config["file"], parents, statement
        for index in statement.get("includes", []):
            included = configs[index]
            yield from statements(configs, included, included["parsed"], parents)
        yield from statements(
            configs, config, statement.get("block", []), (*parents, statement)
        )


def place(parents):
    match parents:
        case [
            {"directive": "http"},
            {"directive": "server", "block": server},
            {"directive": "location", "args": location},
        ]:
            names = [s["args"][0] for s in server if s["directive"] == "server_name"]
            return names[0] if names else None, " ".join(location)
    return None


def findings(payload, proxy_passes):
    unmatched = Counter(
        ((p["server"], p["location"]), p["proxyPass"]) for p in proxy_passes
    )
    configs = payload["config"]
    walked = list(statements(configs, configs[0], configs[0]["parsed"]))
    runtime = {
        (file, statement["line"])
        for file, _, statement in walked
        if statement["directive"] == "include"
        and not statement["args"][0].startswith("/nix/store/")
    }
    found = [
        error["error"]
        for error in payload["errors"]
        if (error.get("file"), error.get("line")) not in runtime
    ]
    for file, parents, statement in walked:
        directive, args = statement["directive"], statement["args"]
        if directive == "proxy_pass":
            key = (place(parents), args[0])
            if unmatched[key] > 0:
                unmatched[key] -= 1
                continue
            reason = "does not come from a location's proxyPass, so the upstream checks do not read it. Use the location's proxyPass."
        elif directive == "upstream":
            reason = "is an upstream block, which the upstream checks do not read. Use the location's proxyPass."
        elif directive == "log_format" and any(QUERY.search(arg) for arg in args[1:]):
            reason = (
                "records the query string or the referer, where clients pass tokens."
            )
        elif (
            directive == "access_log"
            and args[0] != "off"
            and args[1:2] in ([], ["combined"])
        ):
            reason = "uses the default combined format, which records the query string."
        else:
            continue
        found.append(f"{file}:{statement['line']}: {directive} {args[0]} {reason}")
    return found


if __name__ == "__main__":
    with open(sys.argv[1]) as payload:
        sys.exit(
            "\n".join(findings(json.load(payload), json.loads(sys.argv[2]))) or None
        )
