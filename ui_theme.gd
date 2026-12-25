extends RefCounted

# Shared viewport-space UI tokens. These values are intentionally independent of
# the simulation's logical cell scale.
const TITLE_SIZE := 14
const SECTION_SIZE := 11
const BODY_SIZE := 11
const HELPER_SIZE := 10
const CONTROL_SIZE := 11
const STATUS_SIZE := 14
const CONTROL_HEIGHT := 28.0
const PANEL_PADDING := 10
const ROW_GAP := 4
const SECTION_GAP := 8
const BORDER_WIDTH := 2
const CORNER_RADIUS := 12

const PANEL_BACKGROUND := Color(0.018, 0.035, 0.075, 0.97)
const PANEL_BORDER := Color(0.42, 0.67, 0.88, 0.95)
const CONTROL_BACKGROUND := Color("#15243B")
const CONTROL_BORDER := Color("#35547C")
const CONTROL_HOVER := Color("#1B3150")
const CONTROL_PRESSED := Color("#263C60")
const TEXT := Color("#E7F1FF")
const MUTED_TEXT := Color("#AFC4E5")
const CYAN := Color("#BDF7FF")
const GOLD := Color("#FFD166")
const ERROR := Color("#FF8A8A")
const AMBER := Color("#FFB86B")
const SWARM_COLORS := [Color("#59E1FF"), Color("#FF9EC7"), Color("#B9A7FF"), Color("#FFC56B")]

static func panel_style() -> StyleBoxFlat:
    var style := StyleBoxFlat.new()
    style.bg_color = PANEL_BACKGROUND
    style.border_color = PANEL_BORDER
    style.set_border_width_all(BORDER_WIDTH)
    style.set_corner_radius_all(CORNER_RADIUS)
    style.shadow_color = Color(0, 0, 0, 0.48)
    style.shadow_size = 14
    return style

static func control_style() -> StyleBoxFlat:
    var style := StyleBoxFlat.new()
    style.bg_color = CONTROL_BACKGROUND
    style.border_color = CONTROL_BORDER
    style.set_border_width_all(1)
    style.set_corner_radius_all(6)
    style.content_margin_left = 8
    style.content_margin_right = 8
    return style
