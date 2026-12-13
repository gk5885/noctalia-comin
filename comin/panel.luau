-- Details panel for the comin bar widget: what's running, what's next,
-- when each remote was last checked, and what went wrong if anything did.
-- Refreshes every few seconds while open. Clicking a commit opens it on
-- the web side of the remote it came from. While a deploy waits for
-- confirmation, an Accept button runs `comin confirmation accept`: a
-- labelled button in an open panel, so unlike a click on the bar it can't
-- happen by accident. When a deploy changed the kernel, a Reboot button
-- does `systemctl reboot`; it ends the session, so it takes a second click
-- to confirm.

local comin = require("./common.luau")
local LOOK, short, firstLine, gitOf, describe, classify, failure =
  comin.LOOK, comin.short, comin.firstLine, comin.gitOf, comin.describe, comin.classify, comin.failure

local REBOOT_ARM_SECONDS = 5

local status, why = nil, nil
local accepting = false
-- Seconds left to confirm a reboot; 0 when not armed.
local rebootArmed = 0
local rebooting = false
-- Defined at the bottom; declared here so the accept button can reach them.
local render, refresh
local ticks = 0

-- "2026-11-27T18:49:03.47Z" -> "3 min ago", or the raw time if the
-- runtime has no os.time.
local function ago(stamp)
  if not stamp or stamp == "" then
    return "never"
  end
  local y, mo, d, h, mi, sec = string.match(stamp, "^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then
    return stamp
  end
  local ok, delta = pcall(function()
    -- os.time reads a table as local time; correct by this zone's offset.
    local now = os.time()
    local offset = os.time(os.date("!*t", now)) - now
    local t = os.time({
      year = tonumber(y),
      month = tonumber(mo),
      day = tonumber(d),
      hour = tonumber(h),
      min = tonumber(mi),
      sec = tonumber(sec),
    }) - offset
    return now - t
  end)
  if not ok then
    return string.format("%s:%s UTC", h, mi)
  end
  if delta < 60 then
    return "just now"
  elseif delta < 3600 then
    return string.format("%d min ago", delta // 60)
  elseif delta < 86400 then
    return string.format("%d h ago", delta // 3600)
  end
  return string.format("%d days ago", delta // 86400)
end

local function heading(text)
  return ui.label({ text = text, fontSize = 11, fontWeight = "bold", color = "on_surface_variant" })
end

local function commit(git)
  local url = comin.commitUrl(git)
  local line = ui.label({ text = describe(git), fontFamily = "monospace" })
  if url then
    line = ui.button({
      text = describe(git),
      glyph = "external-link",
      variant = "ghost",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "Open in the browser",
      onClick = function()
        noctalia.runAsync({ comin.setting("xdg_open_path", "xdg-open"), url })
        panel.close()
      end,
    })
  end
  return ui.column({ gap = 2 }, {
    line,
    ui.label({ text = firstLine(git.selected_commit_msg), color = "on_surface_variant", maxLines = 2 }),
  })
end

local function note(glyph, color, text)
  return ui.row({ gap = 8, align = "center" }, {
    ui.glyph({ name = glyph, size = 16, color = color }),
    ui.label({ text = text, color = color, maxLines = 6, flexGrow = 1 }),
  })
end

-- comin's accept takes no generation: it confirms whatever is waiting when
-- it runs, which is what the panel shows unless comin swapped in a newer
-- build in the last few seconds.
local function acceptButton(git)
  return ui.button({
    text = accepting and "Accepting…" or ("Accept and deploy " .. short(git.selected_commit_id)),
    glyph = "cloud-download",
    variant = "primary",
    enabled = not accepting,
    onClick = function()
      accepting = true
      render()
      noctalia.runAsync({ comin.comin(), "confirmation", "accept" }, function(result)
        accepting = false
        if result.exitCode ~= 0 then
          noctalia.notifyError("comin", "Accept failed: " .. firstLine(result.stderr))
        end
        refresh()
      end)
    end,
  })
end

-- First click arms it, a second within REBOOT_ARM_SECONDS reboots. logind
-- lets the active session reboot; with other sessions open, polkit asks
-- (through noctalia's agent).
local function rebootButton()
  local text = "Reboot now"
  if rebooting then
    text = "Rebooting…"
  elseif rebootArmed > 0 then
    text = "Click again to reboot"
  end
  return ui.button({
    text = text,
    glyph = "rotate-clockwise",
    variant = rebootArmed > 0 and "destructive" or "secondary",
    enabled = not rebooting,
    onClick = function()
      if rebootArmed == 0 then
        rebootArmed = REBOOT_ARM_SECONDS
        render()
        return
      end
      rebootArmed = 0
      rebooting = true
      render()
      noctalia.runAsync({ comin.setting("systemctl_path", "systemctl"), "reboot" }, function(result)
        rebooting = false
        if result.exitCode ~= 0 then
          noctalia.notifyError("comin", "Reboot failed: " .. firstLine(result.stderr))
        end
        render()
      end)
    end,
  })
end

local function body()
  if not status then
    return { ui.label({ text = why or "No status yet.", color = "on_surface_variant", maxLines = 4 }) }
  end

  local state = classify(status)
  local gen = (status.builder or {}).generation or {}
  local dpl = (status.deployer or {}).deployment or {}
  local running, upcoming = gitOf(dpl.generation), gitOf(gen)
  local items = {}

  if running.selected_commit_id then
    table.insert(items, heading("RUNNING"))
    table.insert(items, commit(running))
  end
  if upcoming.selected_commit_id and upcoming.selected_commit_id ~= running.selected_commit_id then
    table.insert(items, heading("NEXT"))
    table.insert(items, commit(upcoming))
  end

  local remotes = (((status.fetcher or {}).git_repository_status or {}).remotes) or {}
  for _, r in remotes do
    table.insert(items, heading(string.upper(r.name or "remote")))
    if r.fetch_error_msg and r.fetch_error_msg ~= "" then
      table.insert(items, note("alert-triangle", "error", "Fetch failed: " .. firstLine(r.fetch_error_msg)))
    else
      table.insert(items, ui.label({ text = "Checked " .. ago(r.fetched_at), color = "on_surface_variant" }))
    end
  end

  if state == "pending" then
    table.insert(items, ui.separator({}))
    table.insert(items, acceptButton(upcoming))
  end
  if state == "failed" then
    table.insert(items, ui.separator({}))
    table.insert(items, note("alert-triangle", "error", failure(status) or "See `comin status`."))
  end
  if state == "retrying" then
    -- attempt_number counts builds only; an evaluation retry leaves it be.
    local attempt = gen.attempt_number or 0
    local text = "An earlier attempt failed: " .. (failure(status) or "?")
    if attempt > 1 then
      text = string.format("Attempt %d failed: %s\nNow on attempt %d.", attempt - 1, failure(status) or "?", attempt)
    end
    table.insert(items, ui.separator({}))
    table.insert(items, note("alert-triangle", "error", text))
  end
  if status.need_to_reboot then
    table.insert(items, ui.separator({}))
    if state ~= "reboot" then
      table.insert(items, note("rotate-clockwise", "tertiary", "Reboot needed"))
    end
    table.insert(items, rebootButton())
  end
  return items
end

function render()
  local state = status and classify(status) or "unknown"
  local look = LOOK[state]
  local children = {
    ui.row({ gap = 10, align = "center" }, {
      ui.glyph({ name = look[1], size = 22, color = look[2] }),
      ui.label({ text = look[3], fontSize = 15, fontWeight = "bold", color = look[2], flexGrow = 1 }),
    }),
    ui.separator({}),
  }
  for _, item in body() do
    table.insert(children, item)
  end
  panel.render(ui.column({ gap = 8, padding = 4 }, children))
end

function refresh()
  comin.fetchStatus(function(s, w)
    status, why = s, w
    render()
  end)
end

function onOpen()
  ticks = 0
  rebootArmed = 0
  render()
  refresh()
  panel.setWantsSecondTicks(true)
end

function update()
  ticks += 1
  if rebootArmed > 0 then
    rebootArmed -= 1
    if rebootArmed == 0 then
      render()
    end
  end
  if ticks % comin.refreshSeconds() == 0 then
    refresh()
  end
end
