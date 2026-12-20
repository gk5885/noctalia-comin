--!nonstrict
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
local short, firstLine, gitOf, describe, classify, failure =
  comin.short, comin.firstLine, comin.gitOf, comin.describe, comin.classify, comin.failure

local REBOOT_ARM_SECONDS = 5
-- For accept and reboot: the longest noctalia allows, since either may wait
-- on a polkit prompt. noctalia kills a command at its timeout (5 s unless
-- given).
local ACTION_TIMEOUT_MS = 60000

local status, why = nil, nil
-- Whether status was read since the panel opened. Until it is, the panel
-- shows what it last saw, but won't accept a deploy on the strength of it.
local fresh = false
local accepting = false
-- Seconds left to confirm a reboot; 0 when not armed.
local rebootArmed = 0
local rebooting = false
-- Defined at the bottom; declared here so the accept button can reach them.
local render, refresh
local ticks = 0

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
      tooltip = noctalia.tr("panel.open_commit"),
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
    text = if accepting
      then noctalia.tr("panel.accepting")
      else noctalia.tr("panel.accept", { commit = short(git.selected_commit_id) }),
    glyph = "cloud-download",
    variant = "primary",
    enabled = fresh and not accepting,
    onClick = function()
      accepting = true
      render()
      local argv = { comin.comin(), "confirmation", "accept" }
      comin.run(argv, function(result)
        accepting = false
        if result.exitCode ~= 0 then
          noctalia.notifyError(
            noctalia.tr("title"),
            noctalia.tr("panel.accept_failed", { error = comin.reason(result, argv[1]) })
          )
        end
        refresh()
      end, ACTION_TIMEOUT_MS)
    end,
  })
end

-- First click arms it, a second within REBOOT_ARM_SECONDS reboots. logind
-- lets the active session reboot; with other sessions open, polkit asks
-- (through noctalia's agent).
local function rebootButton()
  local text = noctalia.tr("panel.reboot")
  if rebooting then
    text = noctalia.tr("panel.rebooting")
  elseif rebootArmed > 0 then
    text = noctalia.tr("panel.reboot_confirm")
  end
  return ui.button({
    text = text,
    glyph = "rotate-clockwise",
    variant = if rebootArmed > 0 then "destructive" else "secondary",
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
      local argv = { comin.setting("systemctl_path", "systemctl"), "reboot" }
      comin.run(argv, function(result)
        rebooting = false
        if result.exitCode ~= 0 then
          noctalia.notifyError(
            noctalia.tr("title"),
            noctalia.tr("panel.reboot_failed", { error = comin.reason(result, argv[1]) })
          )
        end
        render()
      end, ACTION_TIMEOUT_MS)
    end,
  })
end

local function body(state)
  if not status then
    return { ui.label({ text = why or noctalia.tr("panel.no_status"), color = "on_surface_variant", maxLines = 4 }) }
  end

  local gen = (status.builder or {}).generation or {}
  local dpl = (status.deployer or {}).deployment or {}
  local running, upcoming = gitOf(dpl.generation), gitOf(gen)
  local items = {}

  if running.selected_commit_id then
    table.insert(items, heading(noctalia.tr("panel.running")))
    table.insert(items, commit(running))
  end
  if upcoming.selected_commit_id and upcoming.selected_commit_id ~= running.selected_commit_id then
    table.insert(items, heading(noctalia.tr("panel.next")))
    table.insert(items, commit(upcoming))
  end

  for _, r in comin.remotes(status) do
    -- The remote's name, as configured in comin.
    table.insert(items, heading(r.name or noctalia.tr("panel.remote")))
    local err = comin.fetchError(r)
    if err then
      table.insert(
        items,
        note("alert-triangle", "error", noctalia.tr("panel.fetch_failed", { error = firstLine(err) }))
      )
    else
      table.insert(
        items,
        ui.label({
          text = noctalia.tr("panel.checked", { when = comin.ago(r.fetched_at, os.time()) }),
          color = "on_surface_variant",
        })
      )
    end
  end

  if comin.offersAccept(status, state, gen) then
    table.insert(items, ui.separator({}))
    table.insert(items, acceptButton(upcoming))
  end
  if state == "failed" then
    table.insert(items, ui.separator({}))
    table.insert(items, note("alert-triangle", "error", failure(status) or noctalia.tr("panel.see_status")))
  end
  local old = comin.supersededFailure(status)
  if old and state ~= "failed" then
    local err = old.error_msg
    table.insert(items, ui.separator({}))
    table.insert(
      items,
      note(
        "alert-triangle",
        "on_surface_variant",
        noctalia.tr("panel.earlier_deploy_failed", {
          commit = short(gitOf(old.generation).selected_commit_id),
          error = if err and err ~= "" then err else noctalia.tr("panel.see_status"),
        })
      )
    )
  end
  if state == "retrying" then
    -- attempt_number counts builds only; an evaluation retry leaves it be.
    local attempt = gen.attempt_number or 0
    local err = failure(status) or "?"
    local text = noctalia.tr("panel.earlier_attempt_failed", { error = err })
    if attempt > 1 then
      text = noctalia.tr("panel.attempt_failed", { failed = attempt - 1, error = err, current = attempt })
    end
    table.insert(items, ui.separator({}))
    table.insert(items, note("alert-triangle", "error", text))
  end
  if status.need_to_reboot then
    table.insert(items, ui.separator({}))
    if state ~= "reboot" then
      table.insert(items, note("rotate-clockwise", "tertiary", noctalia.tr("panel.reboot_needed")))
    end
    table.insert(items, rebootButton())
  end
  return items
end

function render()
  local state = if status then classify(status) else "unknown"
  local look = comin.LOOK[state]
  local children = {
    ui.row({ gap = 10, align = "center" }, {
      ui.glyph({ name = look[1], size = 22, color = look[2] }),
      ui.label({ text = comin.words(state), fontSize = 15, fontWeight = "bold", color = look[2], flexGrow = 1 }),
    }),
    ui.separator({}),
  }
  -- Scrolls when there's more than the panel's max_height: many remotes,
  -- or a long error.
  table.insert(children, ui.scroll({ gap = 8, flexGrow = 1 }, body(state)))
  panel.render(ui.column({ gap = 8, padding = 4 }, children))
end

function refresh()
  comin.fetchStatus(function(s, w)
    status, why, fresh = s, w, true
    render()
  end)
end

function onOpen()
  ticks = 0
  rebootArmed = 0
  fresh = false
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
