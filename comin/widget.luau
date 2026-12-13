--!nonstrict
-- Bar widget for comin: where this machine's deploys stand, as a glyph
-- colored by state. Click for the details panel (panel.luau).
--
-- It only reads. Accepting a deploy stays a deliberate action in the
-- panel (or `comin confirmation accept`), never a stray click on the bar.

local comin = require("./common.luau")

-- With logo_font set to a Nerd Fonts symbols font, the widget draws the
-- NixOS logo (U+F313) as text, so it takes palette colors like a glyph
-- would. Without it, it shows the per-state Tabler glyphs.
local LOGO = utf8.char(0xF313)
local font = nil
local fontPath = comin.setting("logo_font", nil)
if fontPath then
  local err
  font, err = noctalia.loadFont(fontPath)
  if font then
    barWidget.setFont(font, "inkCentered")
  else
    noctalia.log(`logo_font {fontPath}: {err}; showing glyphs instead`)
  end
end

local function show(state, tooltip)
  local look = comin.LOOK[state]
  if font then
    barWidget.setText(LOGO)
    barWidget.setColor(look[2])
  else
    barWidget.setGlyph(look[1])
    barWidget.setGlyphColor(look[2])
    barWidget.setText("")
  end
  barWidget.setTooltip(tooltip)
end

local function refresh()
  comin.fetchStatus(function(s, why)
    if s then
      local state = comin.classify(s)
      show(state, comin.words(state))
    else
      show("unknown", noctalia.tr("state.unknown_because", { reason = why }))
    end
  end)
end

function update()
  noctalia.setUpdateInterval(comin.refreshSeconds() * 1000)
  refresh()
end

function onClick()
  noctalia.togglePanel(comin.PANEL_ID)
end
