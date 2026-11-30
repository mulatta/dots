import errno
import fcntl
import json
import os
import subprocess
import sys
import tempfile
from collections.abc import Callable
from contextlib import suppress
from pathlib import Path
from typing import Any, Literal, TypedDict
from uuid import UUID


class TransferSpec(TypedDict):
    direction: Literal["pull", "push"]
    name: str
    path: str


class JobError(ValueError):
    pass


class OutcomeUnknown(JobError):
    pass


def job_path(job_id: Any) -> Path:
    try:
        if not isinstance(job_id, str) or str(UUID(job_id)) != job_id:
            raise ValueError
    except ValueError:
        raise JobError("invalid_job_id") from None
    state = Path(os.environ.get("XDG_STATE_HOME", ""))
    if not state.is_absolute():
        state = Path.home() / ".local" / "state"
    return state / "agent-browser" / "transfer" / "jobs" / job_id


def write_record(path: Path, record: dict[str, Any]) -> None:
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as output:
        temporary = Path(output.name)
        try:
            json.dump(record, output)
            output.flush()
            os.fsync(output.fileno())
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def read_result(job: Path) -> dict[str, Any] | None:
    try:
        return json.loads((job / "result.json").read_bytes())
    except FileNotFoundError:
        return None


def current(job: Path, cleanup: Callable[[Path], None] | None) -> dict[str, Any]:
    result = read_result(job)
    if result is not None and (
        cleanup is None or not (job / "temporary.json").exists()
    ):
        return result
    try:
        lease = (job / "lease").open("rb")
    except FileNotFoundError:
        raise JobError("unknown_job") from None
    with lease:
        try:
            fcntl.flock(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if result is not None:
                return result
            return {"jobId": job.name, "state": "running"}
        result = read_result(job)
        if cleanup is not None:
            with suppress(OSError):
                cleanup(job)
        if result is not None:
            return result
        record = {
            "jobId": job.name,
            "state": "outcome_unknown",
            "error": "worker_interrupted",
        }
        write_record(job / "result.json", record)
        return record


def status(
    job_id: Any, *, cleanup: Callable[[Path], None] | None = None
) -> dict[str, Any]:
    return current(job_path(job_id), cleanup)


def existing_request(job: Path, spec: TransferSpec) -> bool:
    try:
        request = json.loads((job / "request.json").read_bytes())
    except FileNotFoundError:
        return False
    if request["spec"] != spec:
        raise JobError("job_conflict")
    return True


def publish(
    job: Path, spec: TransferSpec, pin: Callable[[], list[int] | None]
) -> int | None:
    if existing_request(job, spec):
        return None
    try:
        source = pin()
    except (OSError, ValueError):
        if existing_request(job, spec):
            return None
        raise
    job.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=job.parent) as directory:
        prepared = Path(directory)
        write_record(prepared / "request.json", {"spec": spec, "source": source})
        fd = os.open(prepared / "lease", os.O_CREAT | os.O_EXCL | os.O_RDWR, 0o600)
        with os.fdopen(fd, "rb") as lease:
            fcntl.flock(lease, fcntl.LOCK_EX)
            try:
                prepared.rename(job)
            except OSError as error:
                if error.errno in (errno.EEXIST, errno.ENOTEMPTY) and existing_request(
                    job, spec
                ):
                    return None
                raise
            return os.dup(fd)


def start(
    job_id: Any,
    spec: TransferSpec,
    pin: Callable[[], list[int] | None],
    *,
    cleanup: Callable[[Path], None] | None = None,
) -> dict[str, Any]:
    job = job_path(job_id)
    lease = publish(job, spec, pin)
    if lease is None:
        return current(job, cleanup)
    with os.fdopen(lease, "rb"):
        try:
            subprocess.Popen(
                [
                    sys.executable,
                    str(Path(__file__).with_name("transfer.py")),
                    "--worker",
                    job.name,
                    str(lease),
                ],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
                pass_fds=(lease,),
            )
        except OSError:
            record = {
                "jobId": job.name,
                "state": "failed",
                "error": "worker_start_failed",
            }
            write_record(job / "result.json", record)
            return record
    return {"jobId": job.name, "state": "running"}


def run_worker(
    job_id: str,
    lease_fd: int,
    execute: Callable[[TransferSpec, list[int] | None, Path, int], dict[str, Any]],
) -> None:
    job = job_path(job_id)
    with os.fdopen(lease_fd, "rb"):
        if not os.path.samestat(os.fstat(lease_fd), (job / "lease").stat()):
            raise JobError("invalid_lease")
        try:
            request = json.loads((job / "request.json").read_bytes())
            result = execute(request["spec"], request["source"], job, lease_fd)
            record = {"jobId": job.name, "state": "succeeded", "result": result}
        except OutcomeUnknown as error:
            record = {
                "jobId": job.name,
                "state": "outcome_unknown",
                "error": str(error),
            }
        except JobError as error:
            record = {"jobId": job.name, "state": "failed", "error": str(error)}
        write_record(job / "result.json", record)
