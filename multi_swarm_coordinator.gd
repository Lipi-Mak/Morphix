extends Node2D

const SwarmScript := preload("res://swarm.gd")
const Metrics := preload("res://metrics.gd")
const Config := preload("res://mission_config.gd")
const Pathfinder := preload("res://pathfinder.gd")

const MIN_SWARMS := 2
const MAX_SWARMS := 4
const MIN_MOTES := 2
const MAX_MOTES := 8
const DEADLOCK_WAIT_FRAMES := 45
const SWARM_COLORS := [Color("#59E1FF"), Color("#FF9EC7"), Color("#B9A7FF"), Color("#FFC56B")]
const ROUTE_COLORS := [Color("#8B7BFF"), Color("#FFB86B"), Color("#8DE5C1"), Color("#FFD166")]

@onready var world: Node2D = $"../World"
@onready var primary: Node2D = $"../Swarm"

var swarms: Array[Node2D] = []
var active := false
var overall_metrics := Metrics.new()
var _wait_frames := 0
var _view_key_was_down := false
var _failure_key_was_down := false
var active_swarm_index := 0
var selected_mote_id := -1
var _building_multi_swarm := false
var launched_swarm_ids: Array[String] = []

func _ready() -> void:
    world.layout_changed.connect(_on_layout_changed)
    # World and the primary Swarm are siblings declared before this coordinator, but
    # Godot readies children in reverse order. Wait one idle turn so dynamically
    # created SwarmB can resolve its sibling World in its own _ready callback.
    call_deferred("_sync_mode")

func _physics_process(delta: float) -> void:
    if not active:
        return
    if active_swarm_index >= swarms.size():
        active_swarm_index = 0
    if Input.is_action_just_pressed("reset"):
        _reset_all()
        return
    if Input.is_action_just_pressed("navigate"):
        var mission_control := get_parent().get_parent().get_node_or_null("MissionControl")
        if mission_control != null and mission_control.navigation_suppressed():
            return
        var launch_errors := launch_selected_swarm()
        if not launch_errors.is_empty():
            if mission_control != null:
                mission_control.show_validation_error("SWARM %s NOT LAUNCHED — %s" % [selected_swarm_id(), "\n• ".join(launch_errors)])
    var view_down := Input.is_physical_key_pressed(KEY_V)
    if view_down and not _view_key_was_down:
        for swarm in swarms:
            swarm.toggle_sensor_view()
    _view_key_was_down = view_down
    var failure_down := Input.is_physical_key_pressed(KEY_F)
    if failure_down and not _failure_key_was_down and not swarms.is_empty():
        swarms[active_swarm_index].press_failure_key()
    _failure_key_was_down = failure_down
    var manual_direction := _read_manual_direction()
    if manual_direction != Vector2i.ZERO and not swarms.is_empty():
        swarms[active_swarm_index].request_manual_direction(manual_direction)

    var waited := 0
    for index in swarms.size():
        var swarm: Node2D = swarms[index]
        if not launched_swarm_ids.has(str(swarm.swarm_id)):
            swarm.block_navigation_input()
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
    if _wait_frames >= DEADLOCK_WAIT_FRAMES and not swarms.is_empty():
        swarms[swarms.size() - 1].request_conflict_replan()
        overall_metrics.record_overall_conflict_replan()
        _wait_frames = 0
    _check_overall_result()
    queue_redraw()

func _sync_mode() -> void:
    if world.scenario == "multi_swarm":
        var legacy: Dictionary = _legacy_configuration()
        _enable_multi_swarm(_build_setups(legacy)["setups"], false)
    else:
        _disable_multi_swarm()

func _enable_multi_swarm(setups: Array, start_mission := true) -> void:
    if _building_multi_swarm:
        return
    _building_multi_swarm = true
    _remove_dynamic_swarms()
    if active:
        _disable_multi_swarm()
    if setups.is_empty():
        _building_multi_swarm = false
        return
    swarms = [primary]
    launched_swarm_ids.clear()
    active_swarm_index = 0
    selected_mote_id = -1
    for index in setups.size():
        var setup: Dictionary = setups[index]
        if index == 0:
            primary.configure_multi_swarm(setup["id"], setup["start"], setup["goal"], setup["color"], setup["route_color"], setup["size"])
            continue
        var secondary := Node2D.new()
        secondary.name = "Swarm" + str(setup["id"])
        secondary.set_script(SwarmScript)
        get_parent().add_child(secondary)
        swarms.append(secondary)
    active = true
    await get_tree().process_frame
    for index in setups.size():
        var setup: Dictionary = setups[index]
        var group: Node2D = swarms[index]
        if index > 0:
            group.configure_multi_swarm(setup["id"], setup["start"], setup["goal"], setup["color"], setup["route_color"], setup["size"])
        group.set_multi_label_layout(8.0, world.columns * world.cell_size - 16.0)
    if start_mission:
        overall_metrics.start_overall_mission(world.scenario, swarms.size())
    _building_multi_swarm = false
    _assert_runtime_counts(swarms.size(), swarms[0].motes.size() if not swarms.is_empty() else 0)
    queue_redraw()

func prepare_manual_configuration(configuration) -> void:
    if _building_multi_swarm:
        return
    var values: Dictionary = configuration.as_dictionary() if configuration is Config else configuration
    if values.get("swarm_mode", "SINGLE") != "MULTI":
        if active and world.scenario != "multi_swarm":
            _disable_multi_swarm()
        return
    var count := clampi(int(values.get("swarm_count", 2)), MIN_SWARMS, MAX_SWARMS)
    var mote_count := clampi(int(values.get("swarm_size", 3)), MIN_MOTES, MAX_MOTES)
    if active and not swarms.is_empty() and swarms[0].motes.size() == mote_count:
        if swarms.size() == count:
            _assert_runtime_counts(count, mote_count)
            return
        if count < swarms.size():
            for index in range(count, swarms.size()):
                if is_instance_valid(swarms[index]):
                    swarms[index].queue_free()
            swarms.resize(count)
            active_swarm_index = mini(active_swarm_index, count - 1)
            call_deferred("_assert_runtime_counts", count, mote_count)
            queue_redraw()
            return
        var existing_count := swarms.size()
        for index in range(existing_count, count):
            var secondary := Node2D.new()
            secondary.name = "Swarm" + _swarm_id(index)
            secondary.set_script(SwarmScript)
            get_parent().add_child(secondary)
            secondary.configure_multi_swarm(_swarm_id(index), _fallback_start(index), Vector2i(-1, -1), SWARM_COLORS[index], ROUTE_COLORS[index], mote_count)
            secondary.set_multi_label_layout(8.0, world.columns * world.cell_size - 16.0)
            swarms.append(secondary)
        queue_redraw()
        call_deferred("_assert_runtime_counts", count, mote_count)
        return
    var starts: Array[Vector2i] = []
    if world.scenario == "multi_swarm":
        for entry in world.scenario_definition.get("swarm_setups", []):
            starts.append(entry["start"])
    var candidates := [world.start_cell, Vector2i(3, 3), Vector2i(3, world.rows - 4), Vector2i(2, world.rows / 2)]
    for candidate in candidates:
        if starts.size() >= count:
            break
        if not starts.has(candidate) and world.in_bounds(candidate) and world.is_free(candidate) and world.cluster_fits(candidate, mote_count, 2):
            starts.append(candidate)
    if starts.size() < count:
        return
    var setups: Array = []
    for index in count:
        setups.append({"id": _swarm_id(index), "start": starts[index], "goal": Vector2i(-1, -1), "size": mote_count,
            "color": SWARM_COLORS[index], "route_color": ROUTE_COLORS[index]})
    _enable_multi_swarm(setups, false)

func _apply_destinations_without_reset(destinations: Array) -> void:
    for index in mini(destinations.size(), swarms.size()):
        swarms[index].configured_goal_cell = destinations[index]

func _disable_multi_swarm() -> void:
    for swarm in swarms:
        if is_instance_valid(swarm):
            swarm.clear_coordination_reservations()
    _remove_dynamic_swarms()
    if is_instance_valid(primary):
        primary.clear_multi_swarm_configuration()
    swarms.clear()
    launched_swarm_ids.clear()
    active = false
    selected_mote_id = -1
    _wait_frames = 0
    queue_redraw()

func _remove_dynamic_swarms() -> void:
    var parent := get_parent()
    if parent == null:
        return
    for child in parent.get_children():
        if child == primary or not child is Node2D:
            continue
        if child.get_script() == SwarmScript:
            child.get_parent().remove_child(child)
            child.queue_free()

func _assert_runtime_counts(configured_count: int, mote_count: int) -> void:
    if _building_multi_swarm or not active:
        return
    var actual_swarm_count := swarms.size()
    var actual_mote_count := 0
    for group in swarms:
        if is_instance_valid(group):
            actual_mote_count += group.motes.size()
    assert(actual_swarm_count == configured_count)
    assert(actual_mote_count == configured_count * mote_count)
    if actual_swarm_count != configured_count or actual_mote_count != configured_count * mote_count:
        push_error("MultiSwarmCoordinator count mismatch: actual %d swarms / %d Motes, configured %d / %d" % [actual_swarm_count, actual_mote_count, configured_count, configured_count * mote_count])

func apply_mission_configuration(configuration) -> void:
    var values: Dictionary = configuration.as_dictionary() if configuration is Config else configuration
    if values.get("swarm_mode", "SINGLE") == "MULTI":
        var count := int(values.get("swarm_count", 2))
        var mote_count := int(values.get("swarm_size", 3))
        if active and swarms.size() == count and not swarms.is_empty() and swarms[0].motes.size() == mote_count:
            _apply_destinations_without_reset(values.get("destinations", []))
            for swarm in swarms:
                swarm.apply_mission_configuration(values)
            return
        var built := _build_setups(values)
        if not built["errors"].is_empty():
            push_warning("MultiSwarmCoordinator: " + "; ".join(built["errors"]))
            return
        _enable_multi_swarm(built["setups"])
    else:
        _disable_multi_swarm()
        primary.apply_mission_configuration(values)
        return
    for swarm in swarms:
        swarm.apply_mission_configuration(values)

func _unhandled_input(event: InputEvent) -> void:
    if not active or not event is InputEventKey or not event.pressed or event.echo:
        return
    var selected := -1
    if event.physical_keycode == KEY_1:
        selected = 0
    elif event.physical_keycode == KEY_2:
        selected = 1
    elif event.physical_keycode == KEY_3:
        selected = 2
    elif event.physical_keycode == KEY_4:
        selected = 3
    if selected >= 0 and selected < swarms.size():
        set_active_swarm(selected)
        get_viewport().set_input_as_handled()

func set_active_swarm(index: int) -> void:
    if index < 0 or index >= MAX_SWARMS:
        return
    active_swarm_index = index
    if active:
        clear_selected_mote()
    # Selection changes are control state only. They never request navigation.

func select_swarm_at(logical_position: Vector2) -> bool:
    if not active:
        return false
    var groups: Array = swarms if active else [primary]
    var best_index := -1
    var best_distance := INF
    for group_index in groups.size():
        var group: Node2D = groups[group_index]
        for mote in group.motes:
            var distance: float = mote.position.distance_to(logical_position)
            if distance <= mote.radius * 1.35 and distance < best_distance:
                best_index = group_index
                best_distance = distance
    if best_index < 0:
        return false
    set_active_swarm(best_index)
    return true

func preview_goals(configuration) -> Dictionary:
    var values: Dictionary = configuration.as_dictionary() if configuration is Config else configuration
    if values.get("swarm_mode", "SINGLE") != "MULTI":
        return {"goals": [], "errors": []}
    var built := _build_setups(values)
    var goals: Array[Vector2i] = []
    for destination in values.get("destinations", []):
        goals.append(destination)
    return {"goals": goals, "errors": built["errors"]}

func selected_swarm_id() -> String:
    if active:
        if swarms.is_empty() or active_swarm_index >= swarms.size():
            return ""
        return str(swarms[active_swarm_index].swarm_id)
    return "SINGLE"

func selected_mote_label() -> String:
    if selected_mote_id < 0:
        return ""
    return "MOTE %d" % selected_mote_id

func select_mote(swarm_index: int, mote_id: int) -> bool:
    var groups: Array = swarms if active else [primary]
    if swarm_index < 0 or swarm_index >= groups.size():
        return false
    var group: Node2D = groups[swarm_index]
    for mote in group.motes:
        if mote.mote_id == mote_id:
            active_swarm_index = swarm_index
            clear_selected_mote()
            selected_mote_id = mote_id
            group.set_selected_mote(mote_id)
            return true
    return false

func clear_selected_mote() -> void:
    for group in swarms:
        group.clear_selected_mote()
    if not active and primary != null:
        primary.clear_selected_mote()
    selected_mote_id = -1

func select_mote_at(logical_position: Vector2) -> bool:
    var groups: Array = swarms if active else [primary]
    var best_index := -1
    var best_id := -1
    var best_distance := INF
    for group_index in groups.size():
        var group: Node2D = groups[group_index]
        for mote in group.motes:
            var distance: float = mote.position.distance_to(logical_position)
            if distance <= mote.radius * 1.35 and distance < best_distance:
                best_index = group_index
                best_id = mote.mote_id
                best_distance = distance
    if best_index < 0:
        clear_selected_mote()
        return false
    return select_mote(best_index, best_id)

func _read_manual_direction() -> Vector2i:
    if Input.is_action_pressed("ui_up"):
        return Vector2i.UP
    if Input.is_action_pressed("ui_down"):
        return Vector2i.DOWN
    if Input.is_action_pressed("ui_left"):
        return Vector2i.LEFT
    if Input.is_action_pressed("ui_right"):
        return Vector2i.RIGHT
    return Vector2i.ZERO

func validate_configuration(configuration) -> Array[String]:
    var values: Dictionary = configuration.as_dictionary() if configuration is Config else configuration
    if values.get("swarm_mode", "SINGLE") != "MULTI":
        return []
    return _build_setups(values)["errors"]

func validate_active_destinations() -> Array[String]:
    var errors: Array[String] = []
    var goals := {}
    for group in swarms:
        if group.mote_cells.is_empty() or group.mote_cells.size() != group.motes.size():
            errors.append("Swarm %s has an invalid current formation." % group.swarm_id)
            continue
        for cell in group.mote_cells:
            if not _valid_cell(cell):
                errors.append("Swarm %s has a Mote outside valid ground at %s." % [group.swarm_id, cell])
                break
        var goal: Vector2i = group.configured_goal_cell
        if goal == Vector2i(-1, -1):
            errors.append("Swarm %s has no valid destination for %s." % [group.swarm_id, world.scenario])
            continue
        if not _valid_cell(goal):
            errors.append("Swarm %s has an invalid destination (%s) for %s." % [group.swarm_id, goal, world.scenario])
            continue
        if goals.has(goal):
            errors.append("Swarm %s shares a destination with another swarm." % group.swarm_id)
            continue
        goals[goal] = true
        var planner := Pathfinder.new(world)
        planner.find_group_path(group.anchor_cell, goal, group.motes.size(), 2)
        if not planner.path_found:
            errors.append("Swarm %s has no valid route to %s for %s." % [group.swarm_id, goal, world.scenario])
    return errors

func launch_selected_swarm() -> Array[String]:
    if not active or swarms.is_empty():
        return ["no active multi-swarm configuration"]
    if active_swarm_index < 0 or active_swarm_index >= swarms.size():
        return ["no active swarm is selected"]
    var group: Node2D = swarms[active_swarm_index]
    var swarm_id := str(group.swarm_id)
    if launched_swarm_ids.has(swarm_id) or group.state_name() == "SUCCESS":
        return []
    var reservations: Array[Vector2i] = []
    for other_index in swarms.size():
        if other_index == active_swarm_index:
            continue
        reservations.append_array(swarms[other_index].mote_cells)
        reservations.append_array(swarms[other_index].pending_cells)
    group.set_coordination_reservations(_unique_cells(reservations))
    var errors: Array[String] = []
    if group.mote_cells.is_empty() or group.mote_cells.size() != group.motes.size():
        errors.append("current formation is invalid")
    for cell in group.mote_cells:
        if not _valid_cell(cell):
            errors.append("current formation contains an invalid cell")
            break
    var goal: Vector2i = group.configured_goal_cell
    if goal == Vector2i(-1, -1):
        errors.append("destination is invalid")
    elif not _valid_cell(goal):
        errors.append("destination is invalid")
    elif goal in reservations:
        errors.append("destination is occupied by another swarm")
    else:
        var planner := Pathfinder.new(group._navigation_space)
        planner.find_group_path(group.anchor_cell, goal, group.motes.size(), 2)
        if not planner.path_found:
            errors.append("no route from the current formation")
    group.clear_coordination_reservations()
    if not errors.is_empty():
        return errors
    launched_swarm_ids.append(swarm_id)
    if launched_swarm_ids.size() == 1:
        overall_metrics.start_overall_mission(world.scenario, swarms.size())
    group.request_navigation()
    return []

func _legacy_configuration() -> Dictionary:
    return {"swarm_mode": "MULTI", "swarm_count": 2, "swarm_size": 3, "formation_preference": "AUTO"}

func _build_setups(configuration: Dictionary) -> Dictionary:
    var count := int(configuration.get("swarm_count", 2))
    var mote_count := int(configuration.get("swarm_size", 3))
    var formation := str(configuration.get("formation_preference", "AUTO"))
    var errors: Array[String] = []
    if count < MIN_SWARMS or count > MAX_SWARMS:
        errors.append("Multi-swarm supports %d to %d swarms." % [MIN_SWARMS, MAX_SWARMS])
    if mote_count < MIN_MOTES or mote_count > MAX_MOTES:
        errors.append("Each swarm must contain %d to %d Motes." % [MIN_MOTES, MAX_MOTES])
    if world.scenario == "bridge" and count > 1:
        errors.append("Multi-swarm bridge missions are not supported by the current single-gap geometry.")
    if not errors.is_empty():
        return {"setups": [], "errors": errors}

    var starts: Array[Vector2i] = []
    var goals: Array[Vector2i] = []
    if world.scenario == "multi_swarm":
        for entry in world.scenario_definition.get("swarm_setups", []):
            starts.append(entry["start"])
    var start_candidates := [world.start_cell, Vector2i(3, 3), Vector2i(3, world.rows - 4), Vector2i(2, world.rows / 2)]
    if world.scenario == "large":
        start_candidates = [world.start_cell, Vector2i(2, 12), Vector2i(2, 8), Vector2i(2, 6)]
    var requested_destinations: Array = configuration.get("destinations", [])
    if requested_destinations.size() != count:
        errors.append("Assign a destination to every swarm before launching.")
        return {"setups": [], "errors": errors}
    for destination in requested_destinations:
        goals.append(destination)
    for candidate in start_candidates:
        if starts.size() >= count:
            break
        if not starts.has(candidate):
            starts.append(candidate)
    if starts.size() < count:
        errors.append("The scenario does not have enough deterministic start or goal slots.")
        return {"setups": [], "errors": errors}

    var setups: Array = []
    for index in count:
        var start: Vector2i = starts[index]
        var goal: Vector2i = goals[index]
        if start == goal:
            errors.append("Swarm %s cannot use its start as its destination." % _swarm_id(index))
            continue
        if goals.find(goal) != index:
            errors.append("Destination %s must be distinct from every other swarm destination." % _swarm_id(index))
            continue
        if not _valid_cell(start) or not _valid_cell(goal):
            errors.append("Swarm %s start or goal is outside the grid or blocked." % _swarm_id(index))
            continue
        if _setup_conflicts(setups, start, goal):
            errors.append("Swarm %s would overlap an existing start or goal." % _swarm_id(index))
            continue
        if not world.cluster_fits(start, mote_count, 2):
            errors.append("Swarm %s cannot form %d Motes at its start." % [_swarm_id(index), mote_count])
            continue
        var planner := Pathfinder.new(world)
        var route: Array[Vector2i] = planner.find_group_path(start, goal, mote_count, 2)
        if not planner.path_found:
            errors.append("Swarm %s has no valid route for this configuration." % _swarm_id(index))
            continue
        setups.append({"id": _swarm_id(index), "start": start, "goal": goal, "size": mote_count,
            "color": SWARM_COLORS[index], "route_color": ROUTE_COLORS[index]})
    if formation == "BRIDGE":
        errors.append("BRIDGE formation requires the dedicated bridge mission and is not available for multi-swarm mode.")
    return {"setups": setups if errors.is_empty() else [], "errors": errors}

func _swarm_id(index: int) -> String:
    return ["A", "B", "C", "D"][index]

func _fallback_start(index: int) -> Vector2i:
    var candidates := [world.start_cell, Vector2i(3, 3), Vector2i(3, world.rows - 4), Vector2i(2, world.rows / 2)]
    for candidate in candidates:
        if not _valid_cell(candidate) or not world.cluster_fits(candidate, 3, 2):
            continue
        var occupied := false
        for group in swarms:
            if group.anchor_cell.distance_to(candidate) < 3.0:
                occupied = true
                break
        if not occupied:
            return candidate
    return Vector2i(1, mini(index + 1, world.rows - 2))

func _setup_conflicts(setups: Array, start: Vector2i, goal: Vector2i) -> bool:
    for setup in setups:
        if setup["start"] == start or setup["goal"] == goal or setup["start"] == goal or setup["goal"] == start:
            return true
    return false

func _valid_cell(cell: Vector2i) -> bool:
    return world.in_bounds(cell) and world.is_free(cell) and not world.is_hazard(cell)

func _on_layout_changed() -> void:
    _sync_mode()

func _reset_all() -> void:
    launched_swarm_ids.clear()
    for swarm in swarms:
        swarm.block_navigation_input()
        swarm.clear_mission_configuration()
        swarm.reset_formation()
    _wait_frames = 0

func _check_overall_result() -> void:
    if swarms.is_empty():
        return
    if overall_metrics.overall_current.is_empty():
        return

    var success_count := 0
    var launched_count := 0
    var remaining_progress := false
    var results: Array[String] = []
    for swarm in swarms:
        var state_name: String = swarm.state_name()
        results.append(state_name)
        if state_name == "SUCCESS":
            success_count += 1
        if launched_swarm_ids.has(str(swarm.swarm_id)):
            launched_count += 1
        if not launched_swarm_ids.has(str(swarm.swarm_id)):
            remaining_progress = true
        elif state_name != "SUCCESS" and state_name != "NO_PATH" and state_name != "STALLED":
            remaining_progress = true

    if success_count == swarms.size():
        overall_metrics.set_overall_result("SUCCESS", success_count, 0)
        return

    var all_launched_terminal := launched_count == swarms.size()
    var any_success := success_count > 0
    if remaining_progress and any_success:
        overall_metrics.set_overall_result("PARTIAL SUCCESS", success_count, swarms.size() - success_count)
    elif remaining_progress:
        overall_metrics.set_overall_result("RUNNING", success_count, swarms.size() - success_count)
    elif all_launched_terminal:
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
    for group in swarms:
        var color: Color = group.identity_color
        var start: Vector2 = world.cell_to_world(group.anchor_cell)
        var goal: Vector2 = world.cell_to_world(group.configured_goal_cell)
        var size := float(world.cell_size)
        draw_rect(Rect2(start - Vector2(size, size) / 2.0, Vector2(size, size)), Color(color, 0.12), true)
        draw_arc(start, size * 0.24, 0.0, TAU, 24, color, 2.0, true)
        draw_rect(Rect2(goal - Vector2(size, size) / 2.0, Vector2(size, size)), Color(color, 0.18), true)
        draw_arc(goal, size * 0.3, 0.0, TAU, 24, color, 2.5, true)
