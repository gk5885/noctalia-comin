-- Shared by widget.luau and panel.luau: reading comin's status and
-- deciding which state to show.

local M = {}

M.PANEL_ID = "gk5885/comin:details"

-- glyph, color role, words
M.LOOK = {
  current = { "cloud-check", "on_surface", "Up to date" },
  testing = { "flask", "tertiary", "Running a testing commit" },
  reboot = { "rotate-clockwise", "tertiary", "Up to date, reboot needed" },
  building = { "cloud-cog", "secondary", "Building a new commit" },
  deploying = { "refresh", "secondary", "Deploying" },
  pending = { "cloud-download", "primary", "Waiting for you to accept" },
  suspended = { "cloud-pause", "tertiary", "Suspended" },
  failed = { "cloud-x", "error", "Failed" },
  retrying = { "cloud-x", "error", "Failed, retrying" },
  unknown = { "help-circle", "error", "comin is not answering" },
}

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

function M.describe(git)
  return M.short(git.selected_commit_id)
    .. "  "
    .. (git.selected_remote_name or "?")
    .. "/"
    .. (git.selected_branch_name or "?")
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
  return scheme .. "://" .. host .. "/" .. path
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
  return base .. "/commit/" .. git.selected_commit_id
end

-- Pick one state, most urgent first.
function M.classify(s)
  local b, d = s.builder or {}, s.deployer or {}
  local gen, dpl = b.generation or {}, d.deployment or {}
  local dc = s.deploy_confirmer or {}

  if s.is_suspended then
    return "suspended"
  end
  if dpl.status == "failed" or gen.eval_status == "failed" or gen.build_status == "failed" then
    return "failed"
  end
  -- comin retries a failed build forever, flipping it back to "building"
  -- after 30 seconds. Its error stays until a build succeeds, so an error
  -- on a running build means an earlier attempt failed.
  if (b.is_evaluating or b.is_building) and ((gen.eval_err or "") ~= "" or (gen.build_err or "") ~= "") then
    return "retrying"
  end
  if dc.submitted and dc.submitted ~= "" and dc.submitted ~= dc.confirmed then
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
  if M.gitOf(dpl.generation).selected_branch_is_testing then
    return "testing"
  end
  return "current"
end

-- The error behind a "failed" state, or nil.
function M.failure(s)
  local gen = (s.builder or {}).generation or {}
  local dpl = (s.deployer or {}).deployment or {}
  for _, e in { dpl.error_msg, gen.eval_err, gen.build_err } do
    if e and e ~= "" then
      return e
    end
  end
  return nil
end

-- cb(status) on success, cb(nil, why) when comin can't be read.
function M.fetchStatus(cb)
  noctalia.runAsync({ M.comin(), "status", "--json" }, function(result)
    if result.exitCode ~= 0 then
      cb(nil, M.firstLine(result.stderr))
      return
    end
    local s = noctalia.json.decode(result.stdout)
    if type(s) ~= "table" then
      cb(nil, "unreadable status")
      return
    end
    cb(s)
  end)
end

return M
