import importlib.util
import sys

spec = importlib.util.spec_from_file_location("timers", sys.argv[1])
assert spec and spec.loader
timers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(timers)

listing = [
    {"unit": "backup.timer", "activates": "backup.service", "last": 1_000_000_000},
    {"unit": "fresh.timer", "activates": "fresh.service", "last": None},
    {"unit": "stopped.timer", "activates": "stopped.service", "last": 3_000_000_000},
    {"unit": "skipped.timer", "activates": "skipped.service", "last": 5_000_000_000},
    {"unit": "hung.timer", "activates": "hung.service", "last": 7_000_000_000},
]
show = timers.parse_show(
    "Id=backup.timer\nActiveState=active\nActiveEnterTimestamp=@950\n\n"
    "Id=backup.service\nInactiveEnterTimestamp=@1200\nExecMainExitTimestamp=@1100\nConditionTimestamp=@1000\n\n"
    "Id=fresh.timer\nActiveState=active\nActiveEnterTimestamp=@960\n\n"
    "Id=fresh.service\nInactiveEnterTimestamp=\nExecMainExitTimestamp=\nConditionTimestamp=\n\n"
    "Id=stopped.timer\nActiveState=inactive\nActiveEnterTimestamp=@970\n\n"
    "Id=skipped.service\nInactiveEnterTimestamp=\nExecMainExitTimestamp=\nConditionTimestamp=@5000\nConditionResult=no\n\n"
    "Id=hung.timer\nActiveState=active\nActiveEnterTimestamp=@6000\n\n"
    "Id=hung.service\nInactiveEnterTimestamp=\nExecMainExitTimestamp=\nConditionTimestamp=@7000\nConditionResult=yes\n"
)

assert timers.lines(listing, show, 900) == [
    "systemd_timer,timer=backup.timer,service=backup.service active=1i,active_since=950i,last_trigger=1000i,last_finish=1200i,boot=900i",
    "systemd_timer,timer=fresh.timer,service=fresh.service active=1i,active_since=960i,last_trigger=0i,last_finish=0i,boot=900i",
    "systemd_timer,timer=stopped.timer,service=stopped.service active=0i,active_since=970i,last_trigger=3000i,last_finish=0i,boot=900i",
    "systemd_timer,timer=skipped.timer,service=skipped.service active=0i,active_since=0i,last_trigger=5000i,last_finish=5000i,boot=900i",
    "systemd_timer,timer=hung.timer,service=hung.service active=1i,active_since=6000i,last_trigger=7000i,last_finish=0i,boot=900i",
]
assert timers.escape("a b,c=d") == r"a\ b\,c\=d"
