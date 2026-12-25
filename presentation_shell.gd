extends Node2D

# Presentation-only application shell. The simulation nodes keep their logical
# coordinates and cell size; this node applies one uniform transform to the whole
# simulation so Motes, obstacles, routes, and grid cells cannot be stretched apart.

const TOP_BAR_HEIGHT := 48.0
const BOTTOM_BAR_HEIGHT := 32.0
const PRESENTATION_CELL_SIZE := 36.0
const BASE_WORLD_COLUMNS := 56
const BASE_WORLD_ROWS := 30
const PANEL_GAP := 16.0
const PANEL_WIDTH_RATIO := 0.22
const PANEL_MIN_WIDTH := 300.0
const PANEL_MAX_WIDTH := 360.0
const BAR_COLOR := Color("#081426")
const BAR_LINE := Color("#35547C")
const TEXT_COLOR := Color("#BDF7FF")
const MUTED_COLOR := Color("#AFC4E5")

var world: Node2D
var grid: Node2D
var swarm: Node2D
var coordinator: Node2D
var simulation_root: Node2D
var mission_control: Node
var dashboard: Node
var background: ColorRect
var _visual_scale := 1.0
var _simulation_origin := Vector2.ZERO
var _last_left_open := false
var _last_right_open := false
var _last_swarm_count := 1
var _chrome_layer: CanvasLayer
var _chrome_top: ColorRect
var _chrome_bottom: ColorRect
var _chrome_title: Label
var _chrome_context: Label
var _chrome_controls: Label
var _chrome_status: Label

func _logical_world_size() -> Vector2:
    if world == null:
        return Vector2(1152.0, 624.0)
    return Vector2(world.columns * world.cell_size, world.rows * world.cell_size)

func _base_viewport_size() -> Vector2:
    return Vector2(
        float(ProjectSettings.get_setting("display/window/size/viewport_width", 1440)),
        float(ProjectSettings.get_setting("display/window/size/viewport_height", 900)))

func _layout_viewport_size() -> Vector2:
    var actual := Vector2(get_viewport().size)
    var base := _base_viewport_size()
    if actual.x <= base.x * 1.5:
        return actual
    var stretch := minf(actual.x / maxf(base.x, 1.0), actual.y / maxf(base.y, 1.0))
    return actual / maxf(stretch, 0.001)

func _presentation_stretch_scale() -> float:
    var actual := Vector2(get_viewport().size)
    var base := _base_viewport_size()
    if actual.x <= base.x * 1.5:
        return 1.0
    return maxf(minf(actual.x / maxf(base.x, 1.0), actual.y / maxf(base.y, 1.0)), 0.001)

func _ready() -> void:
    simulation_root = get_node("SimulationRoot")
    world = simulation_root.get_node("World")
    grid = simulation_root.get_node("Grid")
    swarm = simulation_root.get_node("Swarm")
    coordinator = simulation_root.get_node("MultiSwarmCoordinator")
    mission_control = get_node("MissionControl")
    dashboard = get_node("MetricsDashboard")
    background = get_node("Background")
    mission_control.close_panel()
    dashboard.close_panel()
    _build_chrome()
    get_viewport().size_changed.connect(_layout)
    set_process(true)
    _layout()
    queue_redraw()

func _process(_delta: float) -> void:
    if mission_control != null and mission_control.has_method("sync_manual_configuration"):
        mission_control.sync_manual_configuration()
    var left_open: bool = mission_control.is_panel_open()
    var right_open: bool = dashboard.is_panel_open()
    var current_swarm_count: int = coordinator.swarms.size() if coordinator != null else 1
    if left_open != _last_left_open or right_open != _last_right_open or current_swarm_count != _last_swarm_count:
        _layout()
    else:
        _apply_simulation_transform()
    queue_redraw()

func _unhandled_input(event: InputEvent) -> void:
    _handle_mote_click(event)

func _input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed and not event.echo:
        if event.physical_keycode == KEY_M:
            dashboard.toggle_panel()
            get_viewport().set_input_as_handled()
            return
        if event.physical_keycode == KEY_C:
            mission_control.toggle_panel()
            get_viewport().set_input_as_handled()
            return
    # CanvasLayer panels can consume the normal unhandled path. Handle simulation
    # clicks at the root, but leave clicks over either panel to the panel controls.
    _handle_mote_click(event)

func _handle_mote_click(event: InputEvent) -> void:
    if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
        return
    if mission_control != null and mission_control.has_method("contains_screen_point") and mission_control.contains_screen_point(event.position):
        return
    if dashboard != null and dashboard.has_method("contains_screen_point") and dashboard.contains_screen_point(event.position):
        return
    var logical_position: Vector2 = (event.position - _simulation_origin) / maxf(_visual_scale, 0.001)
    if coordinator != null and coordinator.has_method("select_swarm_at"):
        if coordinator.select_swarm_at(logical_position):
            get_viewport().set_input_as_handled()
            return
    var cell := Vector2i(floor(logical_position.x / maxf(world.cell_size, 1)), floor(logical_position.y / maxf(world.cell_size, 1)))
    if mission_control != null and mission_control.has_method("assign_destination_cell"):
        mission_control.assign_destination_cell(cell)
        get_viewport().set_input_as_handled()

func _layout() -> void:
    var physical_viewport := Vector2(get_viewport().size)
    var viewport := _layout_viewport_size()
    # The running window is larger than the project's base viewport, while the
    # canvas transform remains identity. Keep positions in base-viewport space;
    # Godot applies the window stretch once when rendering them.
    var stretch_scale := _presentation_stretch_scale()
    if viewport.x <= 0.0 or viewport.y <= 0.0:
        return
    background.size = viewport
    if not is_equal_approx(background.size.x, viewport.x) or not is_equal_approx(background.size.y, viewport.y):
        push_error("Presentation background does not match the active layout viewport: %s vs %s" % [background.size, viewport])
    var left_open: bool = mission_control.is_panel_open()
    var right_open: bool = dashboard.is_panel_open()
    _last_left_open = left_open
    _last_right_open = right_open
    _last_swarm_count = coordinator.swarms.size() if coordinator != null else 1
    var compact_panel_width := clampf(viewport.x * PANEL_WIDTH_RATIO, PANEL_MIN_WIDTH, PANEL_MAX_WIDTH)
    var left_panel := compact_panel_width if left_open else 0.0
    var right_panel := compact_panel_width if right_open else 0.0
    var simulation_rect := Rect2(
        0.0,
        TOP_BAR_HEIGHT + 8.0,
        viewport.x,
        maxf(180.0, viewport.y - TOP_BAR_HEIGHT - BOTTOM_BAR_HEIGHT - 16.0))
    # Panels are an overlay. Derive the logical cell count from the visible
    # playfield, then use those exact dimensions for the simulation transform.
    # The base world is the minimum deterministic scenario envelope; larger
    # viewports receive additional real free cells instead of decorative lines.
    var minimum_columns := BASE_WORLD_COLUMNS
    var minimum_rows := BASE_WORLD_ROWS
    var playable_height := simulation_rect.size.y
    var presentation_cell_size := minf(PRESENTATION_CELL_SIZE,
        minf(viewport.x / maxf(float(minimum_columns), 1.0),
            playable_height / maxf(float(minimum_rows), 1.0)))
    # Headless scene bootstrap uses a tiny 64x64 viewport before tests assign a
    # real size. Keep the deterministic base map during that transient state.
    if viewport.x >= 320.0 and viewport.y >= 240.0:
        var visible_columns := ceili(viewport.x / maxf(presentation_cell_size, 0.001))
        var visible_rows := ceili(playable_height / maxf(presentation_cell_size, 0.001))
        world.set_viewport_dimensions(visible_columns, visible_rows)
    var logical_world_size := _logical_world_size()
    _visual_scale = presentation_cell_size / maxf(world.cell_size * stretch_scale, 0.001)
    _simulation_origin = simulation_rect.position
    background.set_playfield_transform(_simulation_origin, _visual_scale, world.cell_size)
    _apply_simulation_transform()
    if left_open:
        mission_control.set_panel_layout(Vector2(PANEL_GAP, TOP_BAR_HEIGHT + 8.0), Vector2(left_panel, viewport.y - TOP_BAR_HEIGHT - BOTTOM_BAR_HEIGHT - 16.0))
    if right_open:
        dashboard.set_panel_layout(Vector2(viewport.x - right_panel - PANEL_GAP, TOP_BAR_HEIGHT + 8.0), Vector2(right_panel, viewport.y - TOP_BAR_HEIGHT - BOTTOM_BAR_HEIGHT - 16.0))
    _chrome_top.size = Vector2(viewport.x, TOP_BAR_HEIGHT)
    _chrome_bottom.position = Vector2(0.0, viewport.y - BOTTOM_BAR_HEIGHT)
    _chrome_bottom.size = Vector2(viewport.x, BOTTOM_BAR_HEIGHT)
    _chrome_title.position = Vector2(18.0, 6.0)
    _chrome_context.position = Vector2(18.0, 28.0)
    _chrome_status.position = Vector2(18.0, viewport.y - BOTTOM_BAR_HEIGHT + 8.0)
    queue_redraw()

func _apply_simulation_transform() -> void:
    simulation_root.scale = Vector2.ONE * _visual_scale
    simulation_root.position = _simulation_origin

func _build_chrome() -> void:
    _chrome_layer = CanvasLayer.new()
    _chrome_layer.layer = 40
    add_child(_chrome_layer)
    _chrome_top = ColorRect.new()
    _chrome_top.color = BAR_COLOR
    _chrome_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _chrome_layer.add_child(_chrome_top)
    _chrome_bottom = ColorRect.new()
    _chrome_bottom.color = BAR_COLOR
    _chrome_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _chrome_layer.add_child(_chrome_bottom)
    _chrome_title = _chrome_label("MORPHIX", 18, TEXT_COLOR)
    _chrome_context = _chrome_label("MULTI-AGENT ROBOTICS LAB", 10, MUTED_COLOR)
    _chrome_status = _chrome_label("", 11, MUTED_COLOR)
    _chrome_layer.add_child(_chrome_title)
    _chrome_layer.add_child(_chrome_context)
    _chrome_layer.add_child(_chrome_status)

func _chrome_label(text: String, font_size: int, color: Color) -> Label:
    var label := Label.new()
    label.text = text
    label.add_theme_font_size_override("font_size", font_size)
    label.add_theme_color_override("font_color", color)
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return label

func _draw() -> void:
    var scenario: String = str(world.scenario) if world != null else "baseline"
    var state: String = str(swarm.state_name()) if swarm != null and swarm.has_method("state_name") else "IDLE"
    var mission_label := "(unnamed)"
    if mission_control != null and mission_control.current_configuration != null:
        var configured_label: String = str(mission_control.current_configuration.label).strip_edges()
        if configured_label != "":
            mission_label = configured_label
    _chrome_context.text = "SCENARIO  %s   •   MISSION  %s   •   STATE  %s" % [scenario.to_upper(), mission_label, state]
    var selected := ""
    if coordinator != null and coordinator.has_method("selected_swarm_id") and coordinator.selected_swarm_id() != "":
        selected = "    SELECTED  " + coordinator.selected_swarm_id()
        if coordinator.has_method("selected_mote_label") and coordinator.selected_mote_label() != "":
            selected += " / " + coordinator.selected_mote_label()
    _chrome_status.text = "C  CONTROL    M  RESULTS    V  SENSORS    R  RESET    SPACE  LAUNCH    ARROWS  MOVE    STATE  %s%s" % [state, selected]
