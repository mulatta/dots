import json
import subprocess
import sys
import time

FINISHED = ("InactiveEnterTimestamp", "ExecMainExitTimestamp")


def escape(value: str) -> str:
    return value.replace(",", r"\,").replace("=", r"\=").replace(" ", r"\ ")


def parse_show(text: str) -> dict[str, dict[str, str]]:
    units = {}
    for block in text.strip().split("\n\n"):
        props = dict(line.split("=", 1) for line in block.splitlines() if "=" in line)
        units[props["Id"]] = props
    return units


def stamp(value: str) -> int:
    return int(value.removeprefix("@") or 0)


def lines(listing: list[dict], show: dict[str, dict[str, str]], boot: int) -> list[str]:
    out = []
    for entry in listing:
        timer, service = entry["unit"], entry["activates"]
        props = show.get(service, {})
        timer_props = show.get(timer, {})
        active = int(timer_props.get("ActiveState") == "active")
        since = stamp(timer_props.get("ActiveEnterTimestamp", ""))
        last = (entry["last"] or 0) // 1_000_000
        stamps = [props.get(key, "") for key in FINISHED]
        if props.get("ConditionResult") == "no":
            stamps.append(props.get("ConditionTimestamp", ""))
        finish = max(map(stamp, stamps))
        out.append(
            f"systemd_timer,timer={escape(timer)},service={escape(service)} "
            f"active={active}i,active_since={since}i,last_trigger={last}i,"
            f"last_finish={finish}i,boot={boot}i"
        )
    return out


def main() -> None:
    systemctl = sys.argv[1]
    listing = json.loads(
        subprocess.run(
            [systemctl, "list-timers", "--all", "--output=json"],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
    )
    units = sorted({e["unit"] for e in listing} | {e["activates"] for e in listing})
    properties = [
        f"--property={key}"
        for key in (
            "Id",
            "ActiveState",
            "ActiveEnterTimestamp",
            "ConditionResult",
            "ConditionTimestamp",
            *FINISHED,
        )
    ]
    show = subprocess.run(
        [systemctl, "show", "--timestamp=unix", *properties, *units],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    with open("/proc/uptime") as uptime:
        boot = int(time.time() - float(uptime.read().split()[0]))
    print("\n".join(lines(listing, parse_show(show), boot)))


if __name__ == "__main__":
    main()
