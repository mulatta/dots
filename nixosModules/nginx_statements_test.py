import importlib.util
import sys

spec = importlib.util.spec_from_file_location("nginx_statements", sys.argv[1])
assert spec and spec.loader
nginx_statements = importlib.util.module_from_spec(spec)
spec.loader.exec_module(nginx_statements)


def s(line, directive, *args, block=None, includes=None):
    statement = {"line": line, "directive": directive, "args": list(args)}
    if block is not None:
        statement["block"] = block
    if includes is not None:
        statement["includes"] = includes
    return statement


parsed = [
    s(
        1,
        "http",
        block=[
            s(2, "log_format", "paths", "$remote_addr $request_path $request_id"),
            s(3, "log_format", "full", "escape=json", '{"uri":"${request_uri}"}'),
            s(4, "include", "referer.conf", includes=[1]),
            s(5, "log_format", "token", "$arg_token"),
            s(6, "access_log", "syslog:server=unix:/dev/log", "paths"),
            s(7, "access_log", "/var/log/nginx/access.log"),
            s(8, "access_log", "/var/log/nginx/access.log", "combined", "buffer=32k"),
            s(9, "upstream", "backend", block=[s(10, "server", "127.0.0.1:8080")]),
            s(
                11,
                "server",
                block=[
                    s(12, "server_name", "a.example", "b.example"),
                    s(13, "access_log", "off"),
                    s(
                        14,
                        "location",
                        "/",
                        block=[
                            s(15, "proxy_pass", "http://127.0.0.1:8080"),
                            s(16, "proxy_pass", "http://127.0.0.1:8080"),
                        ],
                    ),
                    s(
                        17,
                        "location",
                        "~",
                        "^/api",
                        block=[
                            s(18, "proxy_pass", "http://127.0.0.1:8081"),
                            s(
                                19,
                                "if",
                                "$host",
                                block=[s(20, "proxy_pass", "http://127.0.0.1:8081")],
                            ),
                        ],
                    ),
                    s(
                        21,
                        "location",
                        "/raw",
                        block=[s(22, "proxy_pass", "http://127.0.0.1:8082")],
                    ),
                ],
            ),
            s(
                23,
                "server",
                block=[
                    s(
                        24,
                        "location",
                        "/",
                        block=[s(25, "proxy_pass", "http://127.0.0.1:8080")],
                    ),
                ],
            ),
        ],
    ),
]
proxy_passes = [
    {"server": "a.example", "location": "/", "proxyPass": "http://127.0.0.1:8080"},
    {
        "server": "a.example",
        "location": "~ ^/api",
        "proxyPass": "http://127.0.0.1:8081",
    },
]

query = "records the query string or the referer, where clients pass tokens."
combined = "uses the default combined format, which records the query string."
text = "does not come from a location's proxyPass, so the upstream checks do not read it. Use the location's proxyPass."
configs = [
    {"file": "nginx.conf", "parsed": parsed},
    {
        "file": "referer.conf",
        "parsed": [s(1, "log_format", "referer", "$HTTP_REFERER")],
    },
]
assert nginx_statements.findings({"errors": [], "config": configs}, proxy_passes) == [
    f"nginx.conf:3: log_format full {query}",
    f"referer.conf:1: log_format referer {query}",
    f"nginx.conf:5: log_format token {query}",
    f"nginx.conf:7: access_log /var/log/nginx/access.log {combined}",
    f"nginx.conf:8: access_log /var/log/nginx/access.log {combined}",
    "nginx.conf:9: upstream backend is an upstream block, which the upstream checks do not read. Use the location's proxyPass.",
    f"nginx.conf:16: proxy_pass http://127.0.0.1:8080 {text}",
    f"nginx.conf:20: proxy_pass http://127.0.0.1:8081 {text}",
    f"nginx.conf:22: proxy_pass http://127.0.0.1:8082 {text}",
    f"nginx.conf:25: proxy_pass http://127.0.0.1:8080 {text}",
]

error = '"proxy_pass" directive is not allowed here in nginx.conf:3'
assert nginx_statements.findings(
    {"errors": [{"error": error}], "config": [{"file": "nginx.conf", "parsed": []}]}, []
) == [error]

missing = "[Errno 2] No such file or directory: '{}'"
assert nginx_statements.findings(
    {
        "errors": [
            {"file": "nginx.conf", "line": 1, "error": missing.format("/run/a.conf")},
            {
                "file": "nginx.conf",
                "line": 2,
                "error": missing.format("/nix/store/b.conf"),
            },
        ],
        "config": [
            {
                "file": "nginx.conf",
                "parsed": [
                    s(1, "include", "/run/a.conf", includes=[]),
                    s(2, "include", "/nix/store/b.conf", includes=[]),
                ],
            }
        ],
    },
    [],
) == [missing.format("/nix/store/b.conf")]
