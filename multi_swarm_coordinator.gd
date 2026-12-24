extends Node2D

const SwarmScript := preload("res://swarm.gd")
const Metrics := preload("res://metrics.gd")
const Config := preload("res://mission_config.gd")

const SWARM_COUNT := 2
const DEADLOCK_WAIT_FRAMES := 45

@onready var world: Node2D = $"../World"
@onready var primary: Node2D = $"../Swarm"

var swarms: Array[Node2D] = []
var active := false
var overall_metrics := Metrics.new()
var _wait_frames := 0
var _view_key_was_down := false
var _failure_key_was_down := false

func _ready() -> void:
	world.layout_changed.connect(_on_layout_changed)
	# World and the primary Swarm are siblings declared before this coordinator, but
	# Godot readies children in reverse order. Wait one idle turn so dynamically
	# created SwarmB can resolve its sibling World in its own _ready callback.
	call_deferred("_sync_mode")

func _physics_process(delta: float) -> void:
	if not active:
		return
	if Input.is_action_just_pressed("reset"):
		_reset_all()
		return
	if Input.is_action_just_pressed("navigate"):
		var mission_control := get_parent().get_node_or_null("MissionControl")
		if mission_control != null and mission_control.navigation_suppressed():
			return
		for swarm in swarms:
			swarm.request_navigation()
	var view_down := Input.is_physical_key_pressed(KEY_V)
	if view_down and not _view_key_was_down:
		for swarm in swarms:
			swarm.toggle_sensor_view()
	_view_key_was_down = view_down
	var failure_down := Input.is_physical_key_pressed(KEY_F)
	if failure_down and not _failure_key_was_down and not swarms.is_empty():
		swarms[0].press_failure_key()
	_failure_key_was_down = failure_down

	var waited := 0
	for index in swarms.size():
		var swarm: Node2D = swarms[index]
		var reservations: Array[Vector2i] = []
		for other_index in swarms.size():
			if other_index == index:
				continue
			var other: Node2D = swarms[other_index]
			reservations.append_array(other.mote_cells)
			reservations.append_array(other.pending_cells)
		swarm.set_coordination_reservations(_unique_cells(reservations))
		swarm.coordinator_tick(delta)
		if swarm.coordination_blocked_last or swarm.status_note.begins_with("SWARM "):
			waited += 1
			if swarm.coordination_blocked_last:
				swarm.metrics.record_conflict_wait()
				overall_metrics.record_overall_conflict_wait()

	for swarm in swarms:
		swarm.clear_coordination_reservations()
	if waited == swarms.size() and waited > 0:
		_wait_frames += 1
	else:
		_wait_frames = 0
	if _wait_frames >= DEADLOCK_WAIT_FRAMES and swarms.size() == SWARM_COUNT:
		swarms[1].request_conflict_replan()
		overall_metrics.record_overall_conflict_replan()
		_wait_frames = 0
	_check_overall_result()
	queue_redraw()

func _sync_mode() -> void:
	if world.scenario == "multi_swarm":
		_enable_multi_swarm()
	else:
		_disable_multi_swarm()

func _enable_multi_swarm() -> void:
	if active:
		return
	var setups: Array = world.scenario_definition.get("swarm_setups", [])
	if setups.size() != SWARM_COUNT:
		push_warning("MultiSwarmCoordinator: multi_swarm requires exactly two swarm setups.")
		return
	swarms = [primary]
	for setup in setups:
		if setup["id"] == "A":
			primary.configure_multi_swarm(setup["id"], setup["start"], setup["goal"], setup["color"], setup["route_color"], setup["size"])
	var secondary := Node2D.new()
	secondary.name = "SwarmB"
	secondary.set_script(SwarmScript)
	get_parent().add_child(secondary)
	await get_tree().process_frame
	for setup in setups:
		if setup["id"] == "B":
			secondary.configure_multi_swarm(setup["id"], setup["start"], setup["goal"], setup["color"], setup["route_color"], setup["size"])
	swarms.append(secondary)
	primary.set_multi_label_layout(8.0, 360.0)
	secondary.set_multi_label_layout(380.0, 360.0)
	active = true
	overall_metrics.start_overall_mission(world.scenario, swarms.size())
	queue_redraw()

func _disable_multi_swarm() -> void:
	if not active:
		return
	for swarm in swarms:
		swarm.clear_coordination_reservations()
	if swarms.size() > 1 and is_instance_valid(swarms[1]):
		swarms[1].queue_free()
	primary.clear_multi_swarm_configuration()
	swarms.clear()
	active = false
	_wait_frames = 0
	queue_redraw()

func apply_mission_configuration(configuration) -> void:
	var values: Dictionary = configuration.as_dictionary() if configuration is Config else configuration
	for swarm in swarms:
		swarm.apply_mission_configuration(values)

func _on_layout_changed() -> void:
	_sync_mode()

func _reset_all() -> void:
	for swarm in swarms:
		swarm.clear_mission_configuration()
		swarm.reset_formation()
	overall_metrics.start_overall_mission(world.scenario, swarms.size())
	_wait_frames = 0

func _check_overall_result() -> void:
	if swarms.size() != SWARM_COUNT:
		return
	var finished := true
	var results: Array[String] = []
	for swarm in swarms:
		var state_name: String = swarm.state_name()
		if state_name != "SUCCESS" and state_name != "NO_PATH" and state_name != "STALLED":
			finished = false
		results.append(state_name)
	if finished and overall_metrics.overall_current.get("result", "") == "RUNNING":
		overall_metrics.finish_overall_mission(results)

func _unique_cells(cells: Array[Vector2i]) -> Array[Vector2i]:
	var unique: Array[Vector2i] = []
	for cell in cells:
		if not unique.has(cell):
			unique.append(cell)
	return unique

func _draw() -> void:
	if not active:
		return
	var setups: Array = world.scenario_definition.get("swarm_setups", [])
	for setup in setups:
		var color: Color = setup["color"]
		var start: Vector2 = world.cell_to_world(setup["start"])
		var goal: Vector2 = world.cell_to_world(setup["goal"])
		var size := float(world.cell_size)
		draw_rect(Rect2(start - Vector2(size, size) / 2.0, Vector2(size, size)), Color(color, 0.12), true)
		draw_arc(start, size * 0.24, 0.0, TAU, 24, color, 2.0, true)
		draw_rect(Rect2(goal - Vector2(size, size) / 2.0, Vector2(size, size)), Color(color, 0.18), true)
		draw_arc(goal, size * 0.3, 0.0, TAU, 24, color, 2.5, true)
