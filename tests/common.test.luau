--!nonstrict
-- Unit tests for comin/common.luau, run with lune: `lune run tests/common.test.luau`.
--
-- common.luau runs inside noctalia, which provides the `noctalia` global.
-- Here it is loaded into an environment with a stand-in for the parts of
-- it the module uses: settings, translations, process spawning and JSON.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

-- The stand-in noctalia ------------------------------------------------------

local config = {}
local lastArgv = nil
local nextResult = nil
-- When false, runAsync refuses to start the command, as noctalia does when
-- too many are in flight.
local canStart = true
local lastTimeout = nil

-- Translations render as their key, with substitutions in sorted order, so
-- tests can check which message was chosen and what went into it.
local function render(key, subst)
  if not subst then
    return key
  end
  local names = {}
  for name in subst do
    table.insert(names, name)
  end
  table.sort(names)
  local parts = {}
  for _, name in names do
    table.insert(parts, `{name}={subst[name]}`)
  end
  return `{key}\{{table.concat(parts, ",")}\}`
end

local noctalia = {
  getConfig = function(key)
    return config[key]
  end,
  tr = render,
  trp = function(key, count, subst)
    local all = { count = count }
    for name, value in subst or {} do
      all[name] = value
    end
    return render(key, all)
  end,
  runAsync = function(argv, cb, timeoutMs)
    lastArgv, lastTimeout = argv, timeoutMs
    if not canStart then
      return false
    end
    cb(nextResult)
    return true
  end,
  json = {
    decode = function(s)
      local ok, value = pcall(serde.decode, "json", s)
      if ok then
        return value
      end
      return nil, tostring(value)
    end,
  },
}

local source = fs.readFile("comin/common.luau")
local comin = luau.load(source, { debugName = "common.luau", environment = { noctalia = noctalia } })()

-- A tiny harness ---------------------------------------------------------------

local failures, count = 0, 0

local function show(v)
  if type(v) == "string" then
    return string.format("%q", v)
  end
  return tostring(v)
end

local function test(name, fn)
  count += 1
  config = {}
  local ok, err = pcall(fn)
  if not ok then
    failures += 1
    print(`FAIL {name}\n     {err}`)
  end
end

local function eq(got, want, what)
  if got ~= want then
    error(`{what or "value"}: got {show(got)}, want {show(want)}`, 2)
  end
end

-- classify ---------------------------------------------------------------------

local function status(overrides)
  local s = {
    builder = { generation = {} },
    deployer = { deployment = { generation = { source = { git = {} } } } },
    deploy_confirmer = {},
  }
  for k, v in overrides or {} do
    s[k] = v
  end
  return s
end

test("classify: nothing going on is current", function()
  eq(comin.classify(status()), "current")
  eq(comin.classify({}), "current", "empty status")
end)

test("classify: suspended outranks everything", function()
  eq(
    comin.classify(status({
      is_suspended = true,
      deployer = { deployment = { status = "failed" } },
      need_to_reboot = true,
    })),
    "suspended"
  )
end)

test("classify: failures", function()
  eq(comin.classify(status({ deployer = { deployment = { status = "failed" } } })), "failed", "deployment")
  eq(comin.classify(status({ builder = { generation = { eval_status = "failed" } } })), "failed", "evaluation")
  eq(comin.classify(status({ builder = { generation = { build_status = "failed" } } })), "failed", "build")
end)

test("classify: a newer generation supersedes a failed deployment", function()
  local failed = { deployment = { status = "failed", error_msg = "boom", generation = { uuid = "g1" } } }
  eq(
    comin.classify(status({ deployer = failed, deploy_confirmer = { submitted = "g2", confirmed = "g1" } })),
    "pending",
    "waiting for accept"
  )
  eq(
    comin.classify(status({ deployer = failed, deploy_confirmer = { submitted = "g2", confirmed = "g2" } })),
    "current",
    "accepted, not yet deploying"
  )
  eq(
    comin.classify(status({ deployer = failed, deploy_confirmer = { submitted = "g1", confirmed = "g1" } })),
    "failed",
    "the failed generation itself"
  )
  eq(comin.classify(status({ deployer = failed })), "failed", "nothing submitted")
  eq(
    comin.classify(status({
      deployer = failed,
      deploy_confirmer = { submitted = "g2", confirmed = "" },
      builder = { generation = { build_status = "failed", build_err = "bad" } },
    })),
    "failed",
    "a failed build still fails"
  )
end)

test("supersededFailure and failure", function()
  local failed = { deployment = { status = "failed", error_msg = "boom", generation = { uuid = "g1" } } }
  local newer = status({ deployer = failed, deploy_confirmer = { submitted = "g2", confirmed = "g1" } })
  eq(comin.supersededFailure(newer), failed.deployment, "superseded")
  eq(comin.failure(newer), nil, "a superseded error is not the failure")
  local same = status({ deployer = failed, deploy_confirmer = { submitted = "g1", confirmed = "g1" } })
  eq(comin.supersededFailure(same), nil, "not superseded")
  eq(comin.failure(same), "boom", "the failure")
  local ok = status({ deploy_confirmer = { submitted = "g2", confirmed = "" } })
  eq(comin.supersededFailure(ok), nil, "no failure")
end)

test("classify: a build running with an earlier error is retrying", function()
  local b = { is_building = true, generation = { build_status = "building", build_err = "boom" } }
  eq(comin.classify(status({ builder = b })), "retrying")
  local e = { is_evaluating = true, generation = { eval_status = "evaluating", eval_err = "bad attr" } }
  eq(comin.classify(status({ builder = e })), "retrying", "evaluation")
end)

test("classify: a cancelled build while a new commit evaluates is building", function()
  -- A new commit cancels the build in flight; until its evaluation ends,
  -- comin reports the replaced generation, cancelled, with its error.
  local b = {
    is_evaluating = true,
    generation = { eval_status = "evaluated", build_status = "canceled", build_err = "context canceled" },
  }
  eq(comin.classify(status({ builder = b })), "building")
end)

test("classify: a failing fetch, below failures and retries", function()
  local remotes = function(...)
    local list = {}
    for _, err in { ... } do
      table.insert(list, { name = "origin", fetch_error_msg = err })
    end
    return { git_repository_status = { remotes = list } }
  end
  eq(comin.classify(status({ fetcher = remotes("ssh: unable to authenticate") })), "fetch_failing")
  eq(comin.classify(status({ fetcher = remotes("", "timeout") })), "fetch_failing", "any remote")
  eq(comin.classify(status({ fetcher = remotes("") })), "current", "no error")
  eq(
    comin.classify(status({
      fetcher = remotes("timeout"),
      builder = { is_building = true, generation = { build_status = "building", build_err = "boom" } },
    })),
    "retrying",
    "retrying outranks"
  )
  eq(
    comin.classify(status({
      fetcher = remotes("timeout"),
      deployer = { deployment = { status = "failed" } },
    })),
    "failed",
    "failure outranks"
  )
  eq(
    comin.classify(status({
      fetcher = remotes("timeout"),
      deploy_confirmer = { submitted = "g1", confirmed = "" },
    })),
    "fetch_failing",
    "outranks pending"
  )
end)

test("offersAccept", function()
  local function check(state, uuid, buildConfirmer)
    local s = status({
      deploy_confirmer = { submitted = "g1", confirmed = "" },
      build_confirmer = buildConfirmer,
    })
    return comin.offersAccept(s, state, { uuid = uuid })
  end
  eq(check("pending", "g1"), true, "pending, waiting generation shown")
  eq(check("fetch_failing", "g1"), true, "fetch failing, waiting generation shown")
  eq(check("current", "g1"), false, "other states")
  eq(check("pending", "g2"), false, "pending, newer generation shown")
  eq(check("fetch_failing", "g2"), false, "fetch failing, newer generation shown")
  eq(check("pending", "g1", { submitted = "g2", confirmed = "" }), false, "a build waits for confirmation")
  eq(comin.offersAccept(status({}), "fetch_failing", {}), false, "nothing waiting")
end)

test("awaitingAccept and fetchError", function()
  eq(comin.awaitingAccept(status({ deploy_confirmer = { submitted = "g1", confirmed = "" } })), true)
  eq(comin.awaitingAccept(status({ deploy_confirmer = { submitted = "g1", confirmed = "g1" } })), false, "confirmed")
  eq(comin.awaitingAccept(status({ deploy_confirmer = { submitted = "" } })), false, "nothing submitted")
  eq(comin.awaitingAccept({}), false, "no confirmer")
  eq(
    comin.awaitingAccept(status({ deploy_confirmer = { submitted = false, confirmed = "" } })),
    false,
    "submitted false"
  )
  eq(comin.fetchError({ fetch_error_msg = "timeout" }), "timeout")
  eq(comin.fetchError({ fetch_error_msg = "" }), nil, "blank")
  eq(comin.fetchError({}), nil, "missing")
  eq(#comin.remotes({}), 0, "no fetcher")
end)

test("classify: a submitted, unconfirmed generation is pending", function()
  eq(comin.classify(status({ deploy_confirmer = { submitted = "g1", confirmed = "" } })), "pending")
  eq(comin.classify(status({ deploy_confirmer = { submitted = "g1", confirmed = "g1" } })), "current", "confirmed")
  eq(comin.classify(status({ deploy_confirmer = { submitted = "", confirmed = "" } })), "current", "nothing")
end)

test("classify: pending outranks deploying and building", function()
  eq(
    comin.classify(status({
      deploy_confirmer = { submitted = "g2", confirmed = "g1" },
      deployer = { is_deploying = true, deployment = {} },
      builder = { is_building = true, generation = {} },
    })),
    "pending"
  )
end)

test("classify: deploying, then building", function()
  eq(comin.classify(status({ deployer = { is_deploying = true, deployment = {} } })), "deploying")
  eq(comin.classify(status({ builder = { is_evaluating = true, generation = {} } })), "building", "evaluating")
  eq(comin.classify(status({ builder = { is_building = true, generation = {} } })), "building", "building")
end)

test("classify: reboot needed, then testing", function()
  eq(comin.classify(status({ need_to_reboot = true })), "reboot")
  local testing = { deployment = { generation = { source = { git = { selected_branch_is_testing = true } } } } }
  eq(comin.classify(status({ deployer = testing })), "testing")
  eq(comin.classify(status({ deployer = testing, need_to_reboot = true })), "reboot", "reboot outranks testing")
end)

test("running", function()
  local function git(commit)
    return { source = { git = { selected_commit_id = commit } } }
  end
  local failed = { deployment = { status = "failed", generation = git("bad") } }
  local store = {
    deployment_switched = "d1",
    deployments = {
      { uuid = "d2", status = "failed", generation = git("bad") },
      { uuid = "d1", status = "done", generation = git("good") },
    },
  }
  local function commit(s)
    return comin.gitOf(comin.running(s)).selected_commit_id
  end
  eq(commit(status({ deployer = failed, store = store })), "good", "the store's switched deployment")
  eq(commit(status({ deployer = failed })), nil, "failed, no store")
  eq(commit(status({ deployer = { deployment = { status = "done", generation = git("ok") } } })), "ok", "no store")
  eq(
    commit(status({
      deployer = { deployment = { status = "done", generation = git("ok") } },
      store = { deployment_switched = "gone", deployments = {} },
    })),
    "ok",
    "switched deployment not in the store"
  )
end)

test("classify: testing goes by the running generation", function()
  local function git(testing)
    return { source = { git = { selected_branch_is_testing = testing } } }
  end
  local s = status({
    deployer = { deployment = { status = "failed", generation = git(false) } },
    deploy_confirmer = { submitted = "g2", confirmed = "g2" },
    store = { deployment_switched = "d1", deployments = { { uuid = "d1", generation = git(true) } } },
  })
  eq(comin.classify(s), "testing")
end)

test("every state has a look", function()
  for _, state in
    {
      "current",
      "testing",
      "reboot",
      "building",
      "deploying",
      "pending",
      "suspended",
      "failed",
      "retrying",
      "fetch_failing",
      "unknown",
    }
  do
    local look = comin.LOOK[state]
    assert(look and type(look[1]) == "string" and type(look[2]) == "string", `no look for {state}`)
    eq(comin.words(state), `state.{state}`, "words")
  end
end)

-- tests/fixtures holds full `comin status --json` answers, one per state, which
-- dev/mock-comin serves. Each must classify as the state it is named after.
test("classify: every fixture is the state it is named for", function()
  local seen = 0
  for _, file in fs.readDir("tests/fixtures") do
    local state = string.match(file, "^(.+)%.json$")
    if state then
      seen += 1
      local s = serde.decode("json", fs.readFile(`tests/fixtures/{file}`))
      eq(comin.classify(s), state, file)
    end
  end
  eq(seen, 10, "fixtures")
end)

-- failure ----------------------------------------------------------------------

test("failure: the first error, deployment first", function()
  eq(comin.failure(status()), nil)
  eq(comin.failure(status({ builder = { generation = { build_err = "b" } } })), "b")
  eq(comin.failure(status({ builder = { generation = { eval_err = "e", build_err = "b" } } })), "e")
  eq(
    comin.failure(status({
      deployer = { deployment = { error_msg = "d" } },
      builder = { generation = { eval_err = "e" } },
    })),
    "d"
  )
  eq(comin.failure(status({ builder = { generation = { eval_err = "", build_err = "b" } } })), "b", "blank skipped")
end)

-- commits and links --------------------------------------------------------------

test("short and describe", function()
  eq(comin.short(nil), "-")
  eq(comin.short(""), "-")
  eq(comin.short("0123456789abcdef"), "0123456789ab")
  eq(
    comin.describe({
      selected_commit_id = "0123456789abcdef",
      selected_remote_name = "origin",
      selected_branch_name = "main",
    }),
    "0123456789ab  origin/main"
  )
  eq(comin.describe({}), "-  ?/?", "missing fields")
end)

test("firstLine", function()
  eq(comin.firstLine("one\ntwo"), "one")
  eq(comin.firstLine(""), "")
  eq(comin.firstLine(nil), "")
end)

test("webBase", function()
  local cases = {
    { "https://github.com/me/nixos", "https://github.com/me/nixos" },
    { "https://github.com/me/nixos.git", "https://github.com/me/nixos" },
    { "https://github.com/me/nixos.git/", "https://github.com/me/nixos" },
    { "http://forgejo.internal/me/nixos.git", "http://forgejo.internal/me/nixos" },
    { "https://user:token@git.example.com:8443/a/b.git", "https://git.example.com:8443/a/b" },
    { "git@github.com:me/nixos.git", "https://github.com/me/nixos" },
    { "ssh://git@forgejo.example:2222/me/nixos.git", "https://forgejo.example/me/nixos" },
    { "git+ssh://git@example.org/me/nixos", "https://example.org/me/nixos" },
    { "git://example.org/repo.git", "https://example.org/repo" },
    { "/var/lib/comin/repo", nil },
    { "file:///var/lib/comin/repo", nil },
    { "https://example.org", nil },
    { "", nil },
  }
  for _, c in cases do
    eq(comin.webBase(c[1]), c[2], c[1])
  end
  eq(comin.webBase(nil), nil, "nil")
end)

test("commitUrl: from the remote, or web_url", function()
  local git = { selected_commit_id = "abc123", selected_remote_url = "git@github.com:me/nixos.git" }
  eq(comin.commitUrl(git), "https://github.com/me/nixos/commit/abc123")

  config.web_url = "https://git.example.com/me/nixos/"
  eq(comin.commitUrl(git), "https://git.example.com/me/nixos/commit/abc123", "web_url, trailing slash")

  config.web_url = ""
  eq(comin.commitUrl(git), "https://github.com/me/nixos/commit/abc123", "blank web_url")

  eq(comin.commitUrl({ selected_remote_url = "git@github.com:me/nixos.git" }), nil, "no commit")
  eq(comin.commitUrl({ selected_commit_id = "abc", selected_remote_url = "/srv/repo" }), nil, "local remote")
end)

-- settings -----------------------------------------------------------------------

test("settings fall back to their defaults", function()
  eq(comin.comin(), "comin")
  config.comin_path = "/opt/comin/bin/comin"
  eq(comin.comin(), "/opt/comin/bin/comin")
  config.comin_path = ""
  eq(comin.comin(), "comin", "blank")

  eq(comin.refreshSeconds(), 5)
  config.refresh_seconds = 30
  eq(comin.refreshSeconds(), 30)
  config.refresh_seconds = 0
  eq(comin.refreshSeconds(), 5, "below 1")
end)

-- time -------------------------------------------------------------------------

test("parseTime: UTC timestamps to Unix time", function()
  eq(comin.parseTime("1970-01-01T00:00:00Z"), 0)
  eq(comin.parseTime("1969-12-31T23:59:59Z"), -1)
  eq(comin.parseTime("2000-03-01T00:00:00Z"), 951868800)
  eq(comin.parseTime("2024-02-29T12:34:56Z"), 1709210096, "leap day")
  eq(comin.parseTime("2026-12-13T20:12:07.017646639Z"), 1797192727, "fractional seconds, as comin writes them")
  eq(comin.parseTime("yesterday"), nil)
  eq(comin.parseTime(nil), nil)
end)

test("ago", function()
  local t = 1797192727 -- 2026-12-13T20:12:07Z
  local stamp = "2026-12-13T20:12:07Z"
  eq(comin.ago(nil, t), "time.never")
  eq(comin.ago("", t), "time.never")
  eq(comin.ago("soon", t), "soon", "not a timestamp")
  eq(comin.ago(stamp, t), "time.just_now")
  eq(comin.ago(stamp, t - 30), "time.just_now", "clock behind")
  eq(comin.ago(stamp, t + 59), "time.just_now")
  eq(comin.ago(stamp, t + 60), "time.minutes_ago{count=1}")
  eq(comin.ago(stamp, t + 3599), "time.minutes_ago{count=59}")
  eq(comin.ago(stamp, t + 3600), "time.hours_ago{count=1}")
  eq(comin.ago(stamp, t + 86399), "time.hours_ago{count=23}")
  eq(comin.ago(stamp, t + 3 * 86400), "time.days_ago{count=3}")
end)

-- reason / run -------------------------------------------------------------------

local function result(overrides)
  local r = { exitCode = 0, stdout = "", stderr = "", timedOut = false }
  for k, v in overrides do
    r[k] = v
  end
  return r
end

test("reason: never empty", function()
  eq(comin.reason(result({ exitCode = 1, stderr = "boom\nmore" }), "comin"), "boom", "stderr's first line")
  eq(
    comin.reason(result({ exitCode = 127 }), "/nix/store/abc-comin-0.14/bin/comin"),
    "command.not_found{command=comin}"
  )
  eq(comin.reason(result({ exitCode = 3 }), "comin"), "command.exit{code=3,command=comin}")
  eq(
    comin.reason(result({ exitCode = -1, timedOut = true, stderr = "x" }), "systemctl"),
    "command.timed_out{command=systemctl}"
  )
end)

test("run: passes the timeout, and calls back when the command can't start", function()
  nextResult = result({ stdout = "ok" })
  local got
  comin.run({ "systemctl", "reboot" }, function(r)
    got = r
  end, 60000)
  eq(got.stdout, "ok")
  eq(lastTimeout, 60000, "timeout")

  canStart = false
  local calls = 0
  comin.run({ "systemctl", "reboot" }, function(r)
    calls += 1
    got = r
  end)
  canStart = true
  eq(calls, 1, "callbacks")
  eq(got.exitCode ~= 0, true, "failed")
  eq(comin.reason(got, "systemctl"), "command.not_started{command=systemctl}")
end)

-- fetchStatus ----------------------------------------------------------------------

local function fetch()
  local got, why
  comin.fetchStatus(function(s, w)
    got, why = s, w
  end)
  return got, why
end

test("fetchStatus: runs comin status --json", function()
  nextResult = { exitCode = 0, stdout = '{"is_suspended": true}', stderr = "" }
  local s = fetch()
  eq(s.is_suspended, true)
  eq(table.concat(lastArgv, " "), "comin status --json")

  config.comin_path = "/opt/comin/bin/comin"
  fetch()
  eq(lastArgv[1], "/opt/comin/bin/comin", "comin_path")
end)

test("fetchStatus: failures", function()
  nextResult = { exitCode = 1, stdout = "", stderr = "dial unix /run/comin.sock: no such file\nmore" }
  local s, why = fetch()
  eq(s, nil)
  eq(why, "dial unix /run/comin.sock: no such file", "first line of stderr")

  nextResult = { exitCode = 0, stdout = "not json", stderr = "" }
  s, why = fetch()
  eq(s, nil)
  eq(why, "status.unreadable")

  -- Not on noctalia's PATH: exit 127, nothing on stderr.
  nextResult = { exitCode = 127, stdout = "", stderr = "" }
  s, why = fetch()
  eq(s, nil)
  eq(why, "command.not_found{command=comin}")
end)

-- --------------------------------------------------------------------------------

print(`{count - failures}/{count} passed`)
if failures > 0 then
  process.exit(1)
end
