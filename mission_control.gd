extends Node2D

const Config := preload("res://mission_config.gd")
const PanelScript := preload("res://mission_control_panel.gd")
const SWARM_COLORS := [Color("#59E1FF"), Color("#FF9EC7"), Color("#B9A7FF"), Color("#FFC56B")]

@onready var world: Node2D = $"../SimulationRoot/World"
@onready var primary: Node2D = $"../SimulationRoot/Swarm"
@onready var coordinator: Node = $"../SimulationRoot/MultiSwarmCoordinator"

var canvas: CanvasLayer
var panel: Panel
var current_configuration
var _suppress_navigation := false
var _mission_launched := false

func _ready() -> void:
    canvas = CanvasLayer.new()
    canvas.layer = 20
    add_child(canvas)
    panel = PanelScript.new()
    canvas.add_child(panel)
    panel.visible = false
    panel.launch_requested.connect(_launch_from_button)
    panel.active_swarm_changed.connect(_on_active_swarm_changed)
    current_configuration = Config.new()
    panel.set_goal(world.goal_cell)

func _process(_delta: float) -> void:
    sync_manual_configuration()

func sync_manual_configuration() -> void:
    if panel == null or coordinator == null:
        return
    var configured_count: int = int(panel.count_spin.value) if panel.mode_option.selected == 1 else 0
    if panel.visible:
        current_configuration = panel.read_configuration(world)
        if not _mission_launched and coordinator.has_method("prepare_manual_configuration"):
            coordinator.prepare_manual_configuration(current_configuration)
    var selected_index: int = coordinator.active_swarm_index if coordinator.active else panel.active_swarm_index()
    panel.set_active_swarm_options(configured_count, selected_index)
    if panel.mode_option.selected == 1 and coordinator.has_method("preview_goals"):
        var draft = panel.read_configuration(world)
        var preview = coordinator.preview_goals(draft)
        panel.set_multi_goals(preview["goals"], preview["errors"])
        panel.set_destination_states(_destination_states(draft.destinations))
        get_parent().get_node("SimulationRoot/Grid").set_preview_goals(panel.destination_values(), SWARM_COLORS)
    else:
        panel.set_goal(world.scenario_definition.get("goal", world.goal_cell))
        get_parent().get_node("SimulationRoot/Grid").set_preview_goals([], [])

func _physics_process(_delta: float) -> void:
    _suppress_navigation = false
    if Input.is_action_just_pressed("reset"):
        current_configuration = Config.new()
        _mission_launched = false
        panel.clear_error()
        if not coordinator.active:
            primary.clear_mission_configuration()
    if Input.is_action_just_pressed("navigate") and panel.visible:
        var configuration = panel.read_configuration(world)
        if configuration.swarm_mode == "MULTI":
            _suppress_navigation = true
            await _launch_configuration(configuration)
            return
        var errors: Array[String] = configuration.validate(world)
        if errors.is_empty():
            var coordination_errors: Array[String] = coordinator.validate_configuration(configuration)
            _suppress_navigation = true
            if coordination_errors.is_empty():
                _launch_configuration(configuration)
            else:
                show_validation_error("MISSION NOT LAUNCHED — Assign a destination to every swarm.\n• " + "\n• ".join(coordination_errors))
        else:
            _suppress_navigation = true
            show_validation_error("MISSION NOT LAUNCHED — Assign a destination to every swarm.\n• " + "\n• ".join(errors))

func toggle_panel() -> void:
    panel.visible = not panel.visible
    if panel.visible:
        panel.clear_error()
        if panel.mode_option.selected == 1 and coordinator.has_method("preview_goals"):
            var preview = coordinator.preview_goals(panel.read_configuration(world))
            panel.set_multi_goals(preview["goals"], preview["errors"])
        else:
            panel.set_goal(world.scenario_definition.get("goal", world.goal_cell))

func navigation_suppressed() -> bool:
    return _suppress_navigation

func mission_launched() -> bool:
    return _mission_launched

func _on_active_swarm_changed(index: int) -> void:
    if coordinator != null and coordinator.has_method("set_active_swarm"):
        coordinator.set_active_swarm(index)

func _destination_states(destinations: Array[Vector2i]) -> Array[String]:
    var states: Array[String] = []
    for destination in destinations:
        if destination == Vector2i(-1, -1):
            states.append("INVALID — assign a destination")
        elif not world.in_bounds(destination) or world.is_blocked(destination) or world.is_hazard(destination):
            states.append("INVALID — blocked or outside world")
        else:
            states.append("VALID")
    return states

func assign_destination_cell(cell: Vector2i) -> bool:
    if panel == null or panel.mode_option.selected != 1:
        return false
    var index: int = coordinator.active_swarm_index
    var error: String = panel.assign_destination(index, cell, world)
    if not error.is_empty():
        panel.set_error(error)
        return false
    panel.clear_error()
    return true

func contains_screen_point(point: Vector2) -> bool:
    return panel != null and panel.visible and panel.get_global_rect().has_point(point)

func set_panel_layout(panel_position: Vector2, panel_size: Vector2) -> void:
    if panel != null:
        var actual := Vector2(get_viewport().size)
        var base := Vector2(
            float(ProjectSettings.get_setting("display/window/size/viewport_width", 1440)),
            float(ProjectSettings.get_setting("display/window/size/viewport_height", 900)))
        var viewport := base if actual.x > base.x * 1.5 else actual
        var safe_position := Vector2(maxf(0.0, panel_position.x), maxf(0.0, panel_position.y))
        var available := Vector2(
            maxf(120.0, viewport.x - safe_position.x - 16.0),
            maxf(120.0, viewport.y - safe_position.y - 32.0 - 8.0))
        var preferred: Vector2 = panel.preferred_panel_size() if panel.has_method("preferred_panel_size") else panel_size
        panel.position = safe_position
        panel.size = Vector2(minf(panel_size.x, available.x), minf(maxf(preferred.y, 120.0), available.y))

func is_panel_open() -> bool:
    return panel != null and panel.visible

func close_panel() -> void:
    if panel != null:
        panel.visible = false

func show_validation_error(message: String) -> void:
    if panel != null:
        panel.visible = true
        panel.set_error(message)
    var dashboard := get_parent().get_node_or_null("MetricsDashboard")
    if dashboard != null and dashboard.has_method("mark_invalid_configuration"):
        dashboard.mark_invalid_configuration(message)

func _launch_from_button(_unused) -> void:
    var configuration = panel.read_configuration(world)
    if configuration.swarm_mode == "MULTI":
        await _launch_configuration(configuration)
        return
    var errors: Array[String] = configuration.validate(world)
    if not errors.is_empty():
        show_validation_error("MISSION NOT LAUNCHED — Assign a destination to every swarm.\n• " + "\n• ".join(errors))
        return
    var coordination_errors: Array[String] = coordinator.validate_configuration(configuration)
    if not coordination_errors.is_empty():
        show_validation_error("MISSION NOT LAUNCHED — Assign a destination to every swarm.\n• " + "\n• ".join(coordination_errors))
        return
    _launch_configuration(configuration)

func _launch_configuration(configuration) -> void:
    await _apply_configuration(configuration)
    if configuration.swarm_mode == "MULTI":
        if not coordinator.active:
            show_validation_error("SWARM %s NOT LAUNCHED — no active multi-swarm configuration" % coordinator.selected_swarm_id())
            return
        var launch_errors: Array[String] = coordinator.launch_selected_swarm()
        if not launch_errors.is_empty():
            show_validation_error("SWARM %s NOT LAUNCHED — %s" % [coordinator.selected_swarm_id(), "\n• ".join(launch_errors)])
            return
    panel.visible = false
    _mission_launched = true
    if not coordinator.active:
        primary.request_navigation()

func _apply_configuration(configuration) -> void:
    current_configuration = configuration.copy()
    world.scenario = configuration.scenario
    await get_tree().process_frame
    if configuration.swarm_mode == "MULTI":
        coordinator.apply_mission_configuration(configuration)
    else:
        primary.apply_mission_configuration(configuration.as_dictionary())
    panel.set_goal(world.scenario_definition.get("goal", world.goal_cell))
