--!nonstrict
-- Shared by widget.luau and panel.luau: reading comin's status, deciding
-- which state to show, and formatting what the panel says about it.

local M = {}

M.PANEL_ID = "gk5885/comin:details"

-- Each state's glyph and color role. Its words are the translation
-- "state.<name>".
M.LOOK = {
  current = { "cloud-check", "on_surface" },
  testing = { "flask", "tertiary" },
  reboot = { "rotate-clockwise", "tertiary" },
  building = { "cloud-cog", "secondary" },
  deploying = { "refresh", "secondary" },
  pending = { "cloud-download", "primary" },
  suspended = { "cloud-pause", "tertiary" },
  failed = { "cloud-x", "error" },
  retrying = { "cloud-x", "error" },
  fetch_failing = { "cloud-off", "error" },
  unknown = { "help-circle", "error" },
}

function M.words(state)
  return noctalia.tr(`state.{state}`)
end

-- A string setting, or its fallback when unset or blank.
function M.setting(key, fallback)
  local v = noctalia.getConfig(key)
  if type(v) ~= "string" or v == "" then
    return fallback
  end
  return v
end

function M.comin()
  return M.setting("comin_path", "comin")
end

function M.refreshSeconds()
  local v = noctalia.getConfig("refresh_seconds")
  if type(v) ~= "number" or v < 1 then
    return 5
  end
  return v
end

function M.short(rev)
  if rev == nil or rev == "" then
    return "-"
  end
  return string.sub(rev, 1, 12)
end

function M.firstLine(s)
  return (string.match(s or "", "^[^\n]*") or "")
end

-- The git source of a generation, or an empty table.
function M.gitOf(gen)
  return (gen and gen.source and gen.source.git) or {}
end

-- The generation this machine runs, or nil when that is unknown. The
-- deployer reports the last deployment, which may have failed, so ask
-- comin's store which deployment the system last switched to. Without a
-- store (older comin), the last deployment is it, unless it failed.
function M.running(s)
  local store = s.store or {}
  local switched = store.deployment_switched
  if type(switched) == "string" and switched ~= "" then
    for _, d in store.deployments or {} do
      if d.uuid == switched then
        return d.generation
      end
    end
  end
  local dpl = (s.deployer or {}).deployment or {}
  if dpl.status ~= "failed" then
    return dpl.generation
  end
  return nil
end

function M.describe(git)
  return `{M.short(git.selected_commit_id)}  {git.selected_remote_name or "?"}/{git.selected_branch_name or "?"}`
end

-- The web address of a git remote: http(s) remotes as they are, ssh and
-- git:// ones as https on the same host, without a trailing ".git". nil
-- for remotes with no web side (local paths, file://).
function M.webBase(remoteUrl)
  local url = remoteUrl or ""
  local scheme, host, path

  -- scp-like: git@host:owner/repo.git
  host, path = string.match(url, "^[^/@:]+@([^/:]+):(.+)$")
  if host then
    scheme = "https"
  else
    local rest
    scheme, rest = string.match(url, "^(%a[%w+.-]*)://(.+)$")
    if not scheme then
      return nil
    end
    host, path = string.match(rest, "^([^/]+)/(.+)$")
    if not host then
      return nil
    end
    host = string.gsub(host, "^[^@]*@", "")
    if scheme == "http" or scheme == "https" then
      -- keep it, port and all
    elseif scheme == "ssh" or scheme == "git" or scheme == "git+ssh" then
      scheme = "https"
      host = string.gsub(host, ":%d+$", "")
    else
      return nil
    end
  end

  path = string.gsub(path, "/+$", "")
  path = string.gsub(path, "%.git$", "")
  return `{scheme}://{host}/{path}`
end

-- The web page for a generation's commit, or nil. The web_url setting,
-- when set, replaces the address worked out from the remote (for a
-- remote fetched under a different name than the one you browse).
function M.commitUrl(git)
  if not git.selected_commit_id then
    return nil
  end
  local base = M.setting("web_url", nil)
  if base then
    base = string.gsub(base, "/+$", "")
  else
    base = M.webBase(git.selected_remote_url)
  end
  if not base then
    return nil
  end
  return `{base}/commit/{git.selected_commit_id}`
end

-- Days from 1970-01-01 to a proleptic Gregorian date (Howard Hinnant's
-- days_from_civil), so a UTC timestamp converts without os.time, which
-- reads its argument as local time.
local function daysFromCivil(y, m, d)
  if m <= 2 then
    y -= 1
  end
  local era = (if y >= 0 then y else y - 399) // 400
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = (153 * mp + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end

-- Unix time of comin's "2026-11-27T18:49:03.47Z", or nil if it isn't one.
function M.parseTime(stamp)
  local y, mo, d, h, mi, s = string.match(stamp or "", "^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then
    return nil
  end
  -- The pattern only matches digits, so every tonumber succeeds.
  local n = function(x): number
    return tonumber(x) :: number
  end
  return daysFromCivil(n(y), n(mo), n(d)) * 86400 + n(h) * 3600 + n(mi) * 60 + n(s)
end

-- How long ago a comin timestamp was, in words. now is a Unix time.
function M.ago(stamp, now)
  if not stamp or stamp == "" then
    return noctalia.tr("time.never")
  end
  local t = M.parseTime(stamp)
  if not t then
    return stamp
  end
  local delta = math.max(0, now - t)
  if delta < 60 then
    return noctalia.tr("time.just_now")
  elseif delta < 3600 then
    return noctalia.trp("time.minutes_ago", delta // 60)
  elseif delta < 86400 then
    return noctalia.trp("time.hours_ago", delta // 3600)
  end
  return noctalia.trp("time.days_ago", delta // 86400)
end

function M.remotes(s)
  return ((s.fetcher or {}).git_repository_status or {}).remotes or {}
end

function M.fetchError(r)
  local e = r.fetch_error_msg
  return if e and e ~= "" then e else nil
end

local function waiting(c)
  c = c or {}
  return type(c.submitted) == "string" and c.submitted ~= "" and c.submitted ~= c.confirmed
end

function M.awaitingAccept(s)
  return waiting(s.deploy_confirmer)
end

-- Accept and deploy names the generation the panel shows, gen, but comin
-- accepts whatever waits, a waiting build before a waiting deployment. So
-- it is offered only when the two agree. A failing fetch masks the pending
-- state, and another remote can still bring the builder a newer one.
function M.offersAccept(s, state, gen)
  return (state == "pending" or state == "fetch_failing")
    and M.awaitingAccept(s)
    and gen.uuid == s.deploy_confirmer.submitted
    and not waiting(s.build_confirmer)
end

-- Whether a generation other than the last deployment's has been submitted
-- for deployment since, confirmed yet or not.
function M.supersedes(s)
  local submitted = (s.deploy_confirmer or {}).submitted
  local dpl = (s.deployer or {}).deployment or {}
  return type(submitted) == "string" and submitted ~= "" and submitted ~= (dpl.generation or {}).uuid
end

-- The last deployment, when it failed but a newer generation has been
-- submitted since. That failure no longer says what comes next, and as the
-- state it would hide the Accept button for the generation that fixes it,
-- so the panel shows it as a note instead. nil otherwise.
function M.supersededFailure(s)
  local dpl = (s.deployer or {}).deployment or {}
  if dpl.status == "failed" and M.supersedes(s) then
    return dpl
  end
  return nil
end

-- Pick one state, most urgent first.
function M.classify(s)
  local b, d = s.builder or {}, s.deployer or {}
  local gen, dpl = b.generation or {}, d.deployment or {}
  if s.is_suspended then
    return "suspended"
  end
  local deployFailed = dpl.status == "failed" and not M.supersedes(s)
  if deployFailed or gen.eval_status == "failed" or gen.build_status == "failed" then
    return "failed"
  end
  -- comin retries a failed build forever, flipping it back to "building"
  -- after 30 seconds. Its error stays until a build succeeds, so an error
  -- on a generation that is evaluating or building again means an earlier
  -- attempt failed. Ask the generation, not the builder: while a new commit
  -- evaluates, comin still reports the generation it replaced, which a
  -- cancelled build leaves "canceled" with an error.
  if
    (gen.eval_status == "evaluating" and (gen.eval_err or "") ~= "")
    or (gen.build_status == "building" and (gen.build_err or "") ~= "")
  then
    return "retrying"
  end
  -- A failing fetch can leave a stale deployment looking up to date.
  for _, r in M.remotes(s) do
    if M.fetchError(r) then
      return "fetch_failing"
    end
  end
  if M.awaitingAccept(s) then
    return "pending"
  end
  if d.is_deploying then
    return "deploying"
  end
  if b.is_evaluating or b.is_building then
    return "building"
  end
  if s.need_to_reboot then
    return "reboot"
  end
  if M.gitOf(M.running(s)).selected_branch_is_testing then
    return "testing"
  end
  return "current"
end

-- The error behind a "failed" state, or nil.
function M.failure(s)
  local gen = (s.builder or {}).generation or {}
  local dpl = (s.deployer or {}).deployment or {}
  local deployErr = if M.supersedes(s) then nil else dpl.error_msg
  for _, e in { deployErr, gen.eval_err, gen.build_err } do
    if e and e ~= "" then
      return e
    end
  end
  return nil
end

-- cb(status) on success, cb(nil, why) when comin can't be read.
-- Why a command failed, in words, and never empty: the first line of its
-- stderr, or failing that what its exit says. A program that isn't there
-- exits 127 with nothing on stderr.
function M.reason(result, program)
  -- comin_path is often a full nix store path; the name is enough.
  program = string.match(program or "", "[^/]*$")
  if result.timedOut then
    return noctalia.tr("command.timed_out", { command = program })
  end
  local line = M.firstLine(result.stderr)
  if line ~= "" then
    return line
  end
  if result.exitCode == 127 then
    return noctalia.tr("command.not_found", { command = program })
  end
  return noctalia.tr("command.exit", { command = program, code = result.exitCode })
end

-- noctalia.runAsync, except that cb runs even when the command can't
-- start (noctalia caps how many run at once): with a result saying so.
function M.run(argv, cb, timeoutMs)
  if not noctalia.runAsync(argv, cb, timeoutMs) then
    cb({
      exitCode = -1,
      stdout = "",
      stderr = noctalia.tr("command.not_started", { command = argv[1] }),
      timedOut = false,
      stdoutTruncated = false,
      stderrTruncated = false,
    })
  end
end

function M.fetchStatus(cb)
  local argv = { M.comin(), "status", "--json" }
  M.run(argv, function(result)
    if result.exitCode ~= 0 then
      cb(nil, M.reason(result, argv[1]))
      return
    end
    local s = noctalia.json.decode(result.stdout)
    if type(s) ~= "table" then
      cb(nil, noctalia.tr("status.unreadable"))
      return
    end
    cb(s)
  end)
end

return M
