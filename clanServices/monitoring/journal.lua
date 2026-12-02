local function generated(id)
  return id ~= "" and id:match("^[%d_-]+$") ~= nil
end

local function collapse_instance(unit)
  local stem, kind = unit:match("^(.*)%.([^.]+)$")
  if not stem then
    return unit
  end
  local session = stem:match("^session%-(.*)$")
  if session and generated(session) then
    return "session." .. kind
  end
  local name, instance = stem:match("^([^@]*)@(.*)$")
  if name and generated(instance) then
    return name .. "@." .. kind
  end
  return unit
end

local function or_unknown(value)
  return value or "?"
end

function journal(_, timestamp, record)
  local out = {
    MESSAGE = record.MESSAGE,
    host = record._HOSTNAME,
    unit = record._SYSTEMD_UNIT and collapse_instance(record._SYSTEMD_UNIT) or record._TRANSPORT,
    priority = record.PRIORITY,
    syslog_identifier = record.SYSLOG_IDENTIFIER,
    pid = record._PID,
    container_name = record.CONTAINER_NAME,
  }
  if record.COREDUMP_CGROUP then
    out.MESSAGE = string.format(
      "%s core dumped (user: %s/%s, command: %s)",
      or_unknown(record.COREDUMP_EXE),
      or_unknown(record.COREDUMP_UID),
      or_unknown(record.COREDUMP_GID),
      or_unknown(record.COREDUMP_CMDLINE)
    )
    out.coredump_unit = record.COREDUMP_CGROUP:match("([^/]*)$")
  end
  return 2, timestamp, out
end

return journal
