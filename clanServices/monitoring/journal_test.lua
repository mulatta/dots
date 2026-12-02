local journal = dofile(arg[1])

local function check(name, got, want)
  if got ~= want then
    error(string.format("%s: got %s, want %s", name, tostring(got), tostring(want)))
  end
end

local function unit_of(fields)
  local code, _, out = journal(nil, 0, fields)
  check("code", code, 2)
  return out.unit
end

check("session", unit_of({ _SYSTEMD_UNIT = "session-42.scope" }), "session.scope")
check("named session", unit_of({ _SYSTEMD_UNIT = "session-abc.scope" }), "session-abc.scope")
check("plain", unit_of({ _SYSTEMD_UNIT = "sshd.service" }), "sshd.service")
check("coredump", unit_of({ _SYSTEMD_UNIT = "systemd-coredump@7-882314-0.service" }), "systemd-coredump@.service")
check("user", unit_of({ _SYSTEMD_UNIT = "user@1000.service" }), "user@.service")
check("getty", unit_of({ _SYSTEMD_UNIT = "getty@tty1.service" }), "getty@tty1.service")
check("transport", unit_of({ _TRANSPORT = "kernel" }), "kernel")

local _, _, out = journal(nil, 0, {
  MESSAGE = "Process 12 (x) of user 0 dumped core.",
  _HOSTNAME = "host-a",
  _SYSTEMD_UNIT = "systemd-coredump@1-2-0.service",
  COREDUMP_CGROUP = "/system.slice/foo.service",
  COREDUMP_EXE = "/bin/foo",
  COREDUMP_UID = "0",
  COREDUMP_GID = "0",
  COREDUMP_CMDLINE = "foo --bar",
  _SOURCE_REALTIME_TIMESTAMP = "1",
})
check("coredump message", out.MESSAGE, "/bin/foo core dumped (user: 0/0, command: foo --bar)")
check("coredump unit", out.coredump_unit, "foo.service")
check("host", out.host, "host-a")
check("dropped field", out._SOURCE_REALTIME_TIMESTAMP, nil)

print("ok")
