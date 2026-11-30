#!/usr/bin/env python3
import importlib
import json
import os
import sys
import time
from pathlib import Path

root = Path(os.environ["HOME"])
if Path(sys.argv[0]).name == "rbw":
    if (root / "locked").exists():
        sys.exit(1)
    if sys.argv[1] == "get":
        url = importlib.import_module("transfer").S3_URL
        login = {"username": "test", "password": "test", "uris": [{"uri": url}]}
        print(json.dumps({"data": login}))
else:
    args = sys.argv[1:]
    with (root / "requests").open("a") as record:
        print(json.dumps(args), file=record)
    deadline = time.monotonic() + 6
    while (root / "hold").exists():
        if time.monotonic() >= deadline:
            sys.exit(28)
        time.sleep(0.02)
    if "--upload-file" in args:
        upload = Path(args[args.index("--upload-file") + 1])
        (root / "uploaded").write_bytes(upload.read_bytes())
        if (root / "disconnect").exists():
            sys.exit(52)
        if "--write-out" in args:
            print("200", end="")
    else:
        sys.stdout.buffer.write((root / "download").read_bytes())
