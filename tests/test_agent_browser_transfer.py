import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

PLUGIN = Path(__file__).resolve().parents[1] / "home/.agent-browser/plugins/transfer.py"
PROTOCOL = "agent-browser.plugin.v1"
CONTENT = b"sample\x00file\n"
FILE_LIMIT = 5 * 1024**3


class TransferTest(unittest.TestCase):
    def setUp(self) -> None:
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.env = {
            "TMPDIR": str(self.root),
            "HOME": str(self.root),
            "XDG_STATE_HOME": str(self.root / "state"),
            "PYTHONDONTWRITEBYTECODE": "1",
            "PYTHONPATH": str(self.root) + os.pathsep + str(PLUGIN.parent),
            "PATH": str(self.root),
        }
        self.job = str(uuid.uuid4())
        self.input = self.root / "sample.bin"
        self.input.write_bytes(CONTENT)
        (self.root / "download").write_bytes(CONTENT)
        (self.root / "python3").symlink_to(sys.executable)
        stub = Path(__file__).resolve().parent / "fixtures/transfer_client.py"
        for tool in ("rbw", "curl"):
            (self.root / tool).symlink_to(stub)

    def call(self, op: str, **request: str) -> dict[str, Any]:
        reply = subprocess.run(
            [sys.executable, str(PLUGIN)],
            input=json.dumps(
                {
                    "protocol": PROTOCOL,
                    "type": "transfer." + op,
                    "capability": "command.run",
                    "request": request,
                }
            ),
            capture_output=True,
            text=True,
            env=self.env,
            timeout=5,
            check=True,
        )
        result = json.loads(reply.stdout)
        self.assertEqual(result["protocol"], PROTOCOL)
        return result

    def data(self, op: str, **request: str) -> dict[str, Any]:
        reply = self.call(op, **request)
        self.assertTrue(reply["success"], reply)
        return reply["data"]

    def start(self, direction: str, **request: str) -> None:
        self.assertEqual(
            self.data("start", jobId=self.job, direction=direction, **request),
            {"jobId": self.job, "state": "running"},
        )

    def finish(self) -> dict[str, Any]:
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            job = self.data("status", jobId=self.job)
            if job["state"] != "running":
                return job
            time.sleep(0.02)
        self.fail("Job did not reach a terminal state")

    def test_unknown_job(self) -> None:
        response = self.call("status", jobId=self.job)
        self.assertFalse(response["success"])
        self.assertEqual(response["error"], "unknown_job")

    def test_pull_and_push_preserve_sync_results(self) -> None:
        digest = hashlib.sha256(CONTENT).hexdigest()
        for mode in ("sync", "async"):
            with self.subTest(mode=mode):
                output = self.root / mode
                for direction, payload, fields in (
                    (
                        "pull",
                        {"name": "sample.bin", "output": str(output)},
                        {"output": str(output)},
                    ),
                    (
                        "push",
                        {"input": str(self.input)},
                        {
                            "browserPath": "/home/neko/staging/uploads/sample.bin",
                            "browserPathReady": False,
                        },
                    ),
                ):
                    if mode == "sync":
                        result = self.data(direction, **payload)
                    else:
                        self.job = str(uuid.uuid4())
                        self.start(direction, **payload)
                        job = self.finish()
                        self.assertEqual(job["state"], "succeeded", job)
                        result = job["result"]
                    self.assertEqual(
                        result, {**fields, "sha256": digest, "bytes": len(CONTENT)}
                    )
                self.assertEqual(output.read_bytes(), CONTENT)
                self.assertEqual((self.root / "uploaded").read_bytes(), CONTENT)

    def test_concurrent_start_and_retry_upload_once(self) -> None:
        hold = self.root / "hold"
        hold.touch()
        request = {"direction": "push", "input": str(self.input), "jobId": self.job}
        try:
            with ThreadPoolExecutor(4) as pool:
                calls = [pool.submit(self.data, "start", **request) for _ in range(4)]
                for call in calls:
                    self.assertEqual(
                        call.result(), {"jobId": self.job, "state": "running"}
                    )
            self.assertEqual(self.data("status", jobId=self.job)["state"], "running")
        finally:
            hold.unlink()
        job = self.finish()
        self.assertEqual(job["state"], "succeeded", job)
        self.input.unlink()
        self.assertEqual(self.data("start", **request, name=self.input.name), job)
        conflict = self.call("start", **request, name="different.bin")
        self.assertFalse(conflict["success"])
        self.assertEqual(conflict["error"], "job_conflict")
        requests = (self.root / "requests").read_text().splitlines()
        self.assertEqual(len(requests), 1)
        self.assertIn("If-None-Match: *", json.loads(requests[0]))

    def test_lost_put_response(self) -> None:
        (self.root / "disconnect").touch()
        self.start("push", input=str(self.input))
        job = self.finish()
        self.assertEqual(job["state"], "outcome_unknown", job)
        self.assertEqual(job["error"], "put_response_lost")
        self.assertEqual((self.root / "uploaded").read_bytes(), CONTENT)
        self.assertEqual(
            self.data("start", jobId=self.job, direction="push", input=str(self.input)),
            job,
        )
        self.assertEqual(len((self.root / "requests").read_text().splitlines()), 1)

    def test_vault_locked_and_destination_exists(self) -> None:
        locked = self.root / "locked"
        locked.touch()
        self.start("push", input=str(self.input))
        job = self.finish()
        self.assertEqual((job["state"], job["error"]), ("failed", "vault_unavailable"))
        locked.unlink()
        self.job = str(uuid.uuid4())
        self.input.write_bytes(b"keep")
        self.start("pull", name="sample.bin", output=str(self.input))
        job = self.finish()
        self.assertEqual((job["state"], job["error"]), ("failed", "destination_exists"))
        self.assertEqual(self.input.read_bytes(), b"keep")

    def test_push_refuses_symlink(self) -> None:
        link = self.root / "source-link"
        link.symlink_to(self.input)
        reply = self.call("start", jobId=self.job, direction="push", input=str(link))
        self.assertFalse(reply["success"])
        self.assertEqual(reply["error"], "invalid_path")
        self.assertFalse((self.root / "requests").exists())

    def test_source_limit_and_replacement(self) -> None:
        with self.input.open("r+b") as source:
            source.truncate(FILE_LIMIT + 1)
        invalid = self.call(
            "start", jobId=self.job, direction="push", input=str(self.input)
        )
        self.assertFalse(invalid["success"])
        self.assertEqual(invalid["error"], "file_too_large")
        with self.input.open("r+b") as source:
            source.truncate(FILE_LIMIT)
        (self.root / "sitecustomize.py").write_text(
            "import os, sys, time\n"
            "from pathlib import Path\n"
            "hold = Path(os.environ['HOME']) / 'hold-worker'\n"
            "if '--worker' in sys.orig_argv:\n"
            "    deadline = time.monotonic() + 6\n"
            "    while hold.exists() and time.monotonic() < deadline:\n"
            "        time.sleep(0.02)\n"
        )
        hold = self.root / "hold-worker"
        hold.touch()
        try:
            self.start("push", input=str(self.input))
            replacement = self.root / "replacement"
            replacement.write_bytes(b"changed")
            replacement.replace(self.input)
        finally:
            hold.unlink()
        job = self.finish()
        self.assertEqual((job["state"], job["error"]), ("failed", "source_changed"))
        self.assertFalse((self.root / "requests").exists())

    def test_worker_dies_after_pull_publication(self) -> None:
        output = self.root / "published"
        (self.root / "sitecustomize.py").write_text(
            "import os\n"
            "link = os.link\n"
            "def publish(src, dst, **kwargs):\n"
            "    link(src, dst, **kwargs)\n"
            "    if os.path.basename(dst) == 'published':\n"
            "        os._exit(1)\n"
            "os.link = publish\n"
        )
        self.start("pull", name="sample.bin", output=str(output))
        job = self.finish()
        self.assertEqual(output.read_bytes(), CONTENT)
        self.assertEqual(job["state"], "outcome_unknown", job)
        self.assertEqual(
            self.data(
                "start",
                jobId=self.job,
                direction="pull",
                name="sample.bin",
                output=str(output),
            ),
            job,
        )
        self.assertEqual(len((self.root / "requests").read_text().splitlines()), 1)
        self.assertEqual(list(self.root.glob(".transfer-*")), [])
