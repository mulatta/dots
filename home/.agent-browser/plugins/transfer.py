#!/usr/bin/env python3
"""Bounded staging transfers through RustFS."""

import errno
import hashlib
import json
import os
import re
import select
import signal
import stat
import subprocess
import sys
import tempfile
import time
import uuid
import xml.etree.ElementTree as ET
from collections.abc import Generator
from contextlib import ExitStack, contextmanager, suppress
from pathlib import Path
from typing import Any
from urllib.parse import quote, urlencode

import transfer_jobs as jobs
from rbw import credential

PROTOCOL = "agent-browser.plugin.v1"
LIMIT = 65536
FILE_LIMIT = 5 * 1024**3
LIST_LIMIT = 4096
CHUNK = 32768
OPERATIONS = {
    "transfer.list",
    "transfer.pull",
    "transfer.push",
    "transfer.start",
    "transfer.status",
}
S3_URL = "https://s3.mulatta.io"
VAULT_ITEM = "neko-rustfs-client"


class TransferError(ValueError):
    pass


class VaultUnavailable(ValueError):
    pass


def name_value(value: Any) -> str:
    if (
        not isinstance(value, str)
        or not value
        or value in {".", ".."}
        or "/" in value
        or any(ord(c) < 32 or 127 <= ord(c) < 160 for c in value)
        or any(0xD800 <= ord(c) <= 0xDFFF for c in value)
        or len(value.encode("utf-8")) > 255
    ):
        raise TransferError("invalid_name")
    return value


def absolute(value: Any) -> str:
    if not isinstance(value, str) or not value.startswith("/") or "\0" in value:
        raise TransferError("absolute_path_required")
    if any(part in {".", ".."} for part in value.split("/")):
        raise TransferError("invalid_path")
    return value


def regular(mode: int) -> None:
    if not stat.S_ISREG(mode):
        raise TransferError("regular_file_required")


@contextmanager
def directory(path: str) -> Generator[int]:
    # Walk every component: O_NOFOLLOW on only the final path is insufficient.
    parts = absolute(path).split("/")
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_NONBLOCK
    fd = os.open("/", flags)
    try:
        for part in filter(None, parts):
            child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        yield fd
    finally:
        os.close(fd)


@contextmanager
def source_file(path: str) -> Generator[int]:
    parent, name = os.path.split(absolute(path))
    name_value(name)
    with directory(parent) as parent_fd:
        fd = os.open(
            name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent_fd
        )
        try:
            info = os.fstat(fd)
            regular(info.st_mode)
            if info.st_size > FILE_LIMIT:
                raise TransferError("file_too_large")
            yield fd
        finally:
            os.close(fd)


@contextmanager
def destination_file(path: str, mode: int, job: Path | None = None) -> Generator[int]:
    parent, name = os.path.split(absolute(path))
    name_value(name)
    with directory(parent) as parent_fd:
        prefix = ".transfer-" + (job.name + "-" if job else "")
        temporary = prefix + uuid.uuid4().hex
        fd = os.open(
            temporary,
            os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_NONBLOCK,
            mode,
            dir_fd=parent_fd,
        )
        info = os.fstat(fd)
        try:
            regular(info.st_mode)
            os.fchmod(fd, mode)
            if job is not None:
                jobs.write_record(
                    job / "temporary.json",
                    {
                        "parent": parent,
                        "name": temporary,
                        "device": info.st_dev,
                        "inode": info.st_ino,
                    },
                )
            yield fd
            os.fsync(fd)
            if not os.path.samestat(
                info, os.stat(temporary, dir_fd=parent_fd, follow_symlinks=False)
            ):
                raise TransferError("temporary_changed")
            # link() publishes atomically and cannot replace an existing name.
            os.link(
                temporary,
                name,
                src_dir_fd=parent_fd,
                dst_dir_fd=parent_fd,
                follow_symlinks=False,
            )
        finally:
            with suppress(OSError):
                unlink_temporary(parent_fd, temporary, info.st_dev, info.st_ino)
                if job is not None:
                    (job / "temporary.json").unlink(missing_ok=True)
            os.close(fd)


def unlink_temporary(parent_fd: int, name: str, device: int, inode: int) -> None:
    try:
        info = os.stat(name, dir_fd=parent_fd, follow_symlinks=False)
    except FileNotFoundError:
        return
    if (info.st_dev, info.st_ino) == (device, inode):
        os.unlink(name, dir_fd=parent_fd)


def cleanup_temporary(job: Path) -> None:
    record = job / "temporary.json"
    try:
        temporary = json.loads(record.read_bytes())
    except FileNotFoundError:
        return
    with directory(temporary["parent"]) as parent_fd:
        unlink_temporary(
            parent_fd, temporary["name"], temporary["device"], temporary["inode"]
        )
    record.unlink(missing_ok=True)


def write_file(fd: int, data: bytes) -> None:
    while data:
        count = os.write(fd, data)
        if not count:
            raise OSError("short_write")
        data = data[count:]


def snapshot(fd: int) -> list[int]:
    info = os.fstat(fd)
    return [info.st_size, info.st_mtime_ns, info.st_ctime_ns, info.st_dev, info.st_ino]


def copy_file(
    source: int, destination: int, pinned: list[int] | None = None
) -> dict[str, Any]:
    before = snapshot(source)
    if pinned is not None and before != pinned:
        raise TransferError("source_changed")
    digest = hashlib.sha256()
    total = 0
    while data := os.read(source, CHUNK):
        total += len(data)
        if total > FILE_LIMIT:
            raise TransferError("file_too_large")
        write_file(destination, data)
        digest.update(data)
    if total != before[0] or snapshot(source) != before:
        raise TransferError("source_changed")
    return {"bytes": total, "sha256": digest.hexdigest()}


class S3:
    def __init__(self, lease: int | None = None) -> None:
        self.lease = lease
        try:
            subprocess.run(
                ["rbw", "unlocked"], capture_output=True, timeout=3, check=True
            )
            response = subprocess.run(
                ["rbw", "get", "--raw", "--", VAULT_ITEM],
                capture_output=True,
                timeout=8,
                check=True,
            )
            entry = json.loads(response.stdout)
            if not isinstance(entry, dict):
                raise TypeError("invalid_vault_item")
            login = credential(entry, S3_URL)
            if not re.fullmatch(r"[A-Za-z0-9_-]+", login["username"]):
                raise ValueError("invalid_access_key")
            if not re.fullmatch(r"[A-Za-z0-9+/=_-]+", login["password"]):
                raise ValueError("invalid_secret_key")
            self.auth = (
                "user = "
                + json.dumps(login["username"] + ":" + login["password"])
                + "\n"
            )
        except (OSError, ValueError, TypeError, subprocess.SubprocessError) as exc:
            raise VaultUnavailable() from exc

    def request(self, url: str, output: Any, upload: int | None = None) -> None:
        args = [
            "curl",
            "-q",
            "--silent",
            "--fail",
            *(
                ["--max-time", "44"]
                if self.lease is None
                else [
                    "--connect-timeout",
                    "10",
                    "--speed-limit",
                    "1",
                    "--speed-time",
                    "15",
                ]
            ),
            "--max-filesize",
            str(FILE_LIMIT),
            "--aws-sigv4",
            "aws:amz:us-east-1:s3",
            "--config",
            "-",
        ]
        fds = () if self.lease is None else (self.lease,)
        if upload is not None:
            args += [
                "--header",
                "If-None-Match: *",
                "--upload-file",
                f"/dev/fd/{upload}",
                "--output",
                os.devnull,
                "--write-out",
                "%{http_code}",
            ]
            fds += (upload,)
        response = subprocess.run(
            [*args, url],
            input=self.auth.encode(),
            stdout=subprocess.PIPE if upload is not None else output,
            stderr=subprocess.DEVNULL,
            pass_fds=fds,
            check=False,
        )
        if upload is not None:
            if response.stdout == b"412":
                raise TransferError("destination_exists")
            if response.returncode == 0 and response.stdout.startswith(b"2"):
                return
            if response.returncode in (5, 6, 7, 35, 60) or response.stdout.startswith(
                (b"3", b"4")
            ):
                raise TransferError("transport_failed")
            raise jobs.OutcomeUnknown("put_response_lost")
        if response.returncode == 28:
            raise TransferError("transfer_stalled")
        if response.returncode == 63:
            raise TransferError("file_too_large")
        response.check_returncode()

    def listing(self, area: str) -> list[dict[str, Any]]:
        if area != "downloads":
            raise ValueError("s3_client_lists_downloads_only")
        query = {"list-type": "2", "prefix": "downloads/", "max-keys": "1000"}
        files: list[dict[str, Any]] = []
        while True:
            with tempfile.TemporaryFile() as output:
                self.request(f"{S3_URL}/neko-transfer?{urlencode(query)}", output)
                output.seek(0)
                page = ET.fromstring(output.read(2 * 1024 * 1024))
            for obj in page.findall("{*}Contents"):
                key = obj.findtext("{*}Key", "")
                if not key.startswith("downloads/"):
                    raise ValueError("invalid_object_key")
                try:
                    name = name_value(key.removeprefix("downloads/"))
                except ValueError:
                    continue
                files.append(
                    {
                        "name": name,
                        "size": int(obj.findtext("{*}Size", "")),
                        "modified": obj.findtext("{*}LastModified"),
                    }
                )
                if len(files) > LIST_LIMIT:
                    raise ValueError("listing_too_large")
            if page.findtext("{*}IsTruncated") != "true":
                return files
            token = page.findtext("{*}NextContinuationToken")
            if not token or token == query.get("continuation-token"):
                raise ValueError("invalid_continuation_token")
            query["continuation-token"] = token

    def pull(self, name: str, path: str, job: Path | None) -> dict[str, Any]:
        with (
            tempfile.TemporaryFile() as data,
            destination_file(path, 0o600, job) as target,
        ):
            self.request(
                f"{S3_URL}/neko-transfer/downloads/{quote(name, safe='')}", data
            )
            data.seek(0)
            return copy_file(data.fileno(), target)

    def push(self, path: str, name: str, pinned: list[int] | None) -> dict[str, Any]:
        with ExitStack() as files:
            try:
                source = files.enter_context(source_file(path))
            except (OSError, TransferError):
                if pinned is not None:
                    raise TransferError("source_changed") from None
                raise
            with tempfile.TemporaryFile() as data:
                result = copy_file(source, data.fileno(), pinned)
                data.seek(0)
                self.request(
                    f"{S3_URL}/neko-transfer/uploads/{quote(name, safe='')}",
                    subprocess.DEVNULL,
                    data.fileno(),
                )
        return {"browserPathReady": False, **result}


def transfer_spec(
    direction: Any, request: dict[str, Any], *, normalize: bool = False
) -> jobs.TransferSpec:
    if direction == "push":
        path = absolute(request.get("input"))
        name = name_value(request.get("name", os.path.basename(path)))
        if name.startswith(".") or name.endswith((".partial", ".crdownload")):
            raise TransferError("reserved_staging_name")
    elif direction == "pull":
        name = name_value(request.get("name"))
        path = absolute(request.get("output"))
    else:
        raise TransferError("invalid_direction")
    if normalize:
        name_value(os.path.basename(path))
        path = "/" + "/".join(filter(None, path.split("/")))
    return {"direction": direction, "path": path, "name": name}


def pin_source(spec: jobs.TransferSpec) -> list[int] | None:
    if spec["direction"] == "push":
        with source_file(spec["path"]) as fd:
            return snapshot(fd)
    return None


def execute(
    spec: jobs.TransferSpec,
    pinned: list[int] | None = None,
    job: Path | None = None,
    lease: int | None = None,
) -> dict[str, Any]:
    s3 = S3(lease)
    name, path = spec["name"], spec["path"]
    if spec["direction"] == "pull":
        return {"output": path, **s3.pull(name, path, job)}
    return {
        "browserPath": "/home/neko/staging/uploads/" + name,
        **s3.push(path, name, pinned),
    }


@contextmanager
def job_errors() -> Generator[None]:
    try:
        yield
    except VaultUnavailable:
        raise jobs.JobError("vault_unavailable") from None
    except TransferError as exc:
        raise jobs.JobError(str(exc)) from None
    except FileExistsError:
        raise jobs.JobError("destination_exists") from None
    except OSError as exc:
        code = (
            "invalid_path"
            if exc.errno in (errno.ELOOP, errno.ENOTDIR)
            else "file_unavailable"
        )
        raise jobs.JobError(code) from None
    except subprocess.CalledProcessError:
        raise jobs.JobError("transport_failed") from None


def execute_job(
    spec: jobs.TransferSpec, pinned: list[int] | None, job: Path, lease: int
) -> dict[str, Any]:
    with job_errors():
        return execute(spec, pinned, job, lease)


def handle(message: Any) -> dict[str, Any]:
    if not isinstance(message, dict) or message.get("protocol") != PROTOCOL:
        raise ValueError("invalid_protocol")
    operation = message.get("type")
    if operation == "plugin.manifest":
        return {
            "manifest": {
                "name": "transfer",
                "capabilities": ["command.run"],
                "description": "Transfer browser staging files",
            }
        }
    if (
        not isinstance(operation, str)
        or operation not in OPERATIONS
        or message.get("capability") != "command.run"
    ):
        raise ValueError("unsupported_request")
    request = message.get("request")
    if not isinstance(request, dict):
        raise TypeError("invalid_request")
    if operation == "transfer.list":
        return {"data": {"files": S3().listing(request.get("area"))}}
    if operation == "transfer.status":
        return {"data": jobs.status(request.get("jobId"), cleanup=cleanup_temporary)}
    if operation == "transfer.start":
        with job_errors():
            spec = transfer_spec(request.get("direction"), request, normalize=True)
            return {
                "data": jobs.start(
                    request.get("jobId"),
                    spec,
                    lambda: pin_source(spec),
                    cleanup=cleanup_temporary,
                )
            }
    try:
        return {
            "data": execute(transfer_spec(operation.removeprefix("transfer."), request))
        }
    except jobs.OutcomeUnknown as exc:
        raise TransferError("transport_failed") from exc


def timeout_handler(signum: int, frame: Any) -> None:
    raise TimeoutError("transfer_deadline")


def main() -> None:
    start = time.monotonic()
    signal.signal(signal.SIGALRM, timeout_handler)
    # Leave cleanup and JSON serialization room inside the caller's 60 seconds.
    signal.setitimer(signal.ITIMER_REAL, 48)
    try:
        raw = sys.stdin.buffer.read(LIMIT + 1)
        if len(raw) > LIMIT:
            raise ValueError("request_too_large")
        body = {"success": True, **handle(json.loads(raw))}
    except jobs.JobError as exc:
        body = {"success": False, "error": str(exc)}
    except VaultUnavailable:
        body = {
            "success": False,
            "error": "Unlock rbw and check the neko-rustfs-client item",
        }
    except (
        ValueError,
        TypeError,
        OSError,
        subprocess.SubprocessError,
        RecursionError,
        ET.ParseError,
    ):
        body = {
            "success": False,
            "error": "Transfer failed; check request, paths and transport access",
        }
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
    # Bound stdout too: a parent that stops draining must not keep us alive.
    output = (json.dumps({"protocol": PROTOCOL, **body}) + "\n").encode("utf-8")
    fd = sys.stdout.fileno()
    os.set_blocking(fd, False)
    while output:
        remaining = start + 50 - time.monotonic()
        if remaining <= 0 or not select.select([], [fd], [], remaining)[1]:
            return
        try:
            written = os.write(fd, output)
        except (BrokenPipeError, BlockingIOError):
            return
        if not written:
            return
        output = output[written:]


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--worker":
        jobs.run_worker(sys.argv[2], int(sys.argv[3]), execute_job)
    else:
        main()
