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
local fontPath = comin.setting("logo_font", nil)
local font = fontPath and noctalia.loadFont(fontPath)
-- Pixels to lower the logo by: centered on its ink it sits a touch above
-- the Tabler glyphs beside it. A spacer of twice that height above it in a
-- centered column does the shifting. Tuned by eye at scale 1.25: 0 sat
-- high, 1 sat low.
local NUDGE = 0.5

local function show(state, tooltip)
  local look = comin.LOOK[state]
  if font then
    barWidget.render(ui.column({ align = "center", tooltip = tooltip }, {
      ui.box({ width = 1, height = 2 * NUDGE }),
      ui.label({ text = LOGO, fontFamily = font, fontSize = 15, baseline = "inkCentered", color = look[2] }),
    }))
  else
    barWidget.setGlyph(look[1])
    barWidget.setGlyphColor(look[2])
    barWidget.setText("")
    barWidget.setTooltip(tooltip)
  end
end

local function refresh()
  comin.fetchStatus(function(s, why)
    if s then
      local state = comin.classify(s)
      show(state, comin.LOOK[state][3])
    else
      show("unknown", comin.LOOK.unknown[3] .. ": " .. (why or "?"))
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
