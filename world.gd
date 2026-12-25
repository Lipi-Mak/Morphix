@tool
extends Node2D

# The World is the single source of truth for the grid layout.
# Other scripts (grid drawing, pathfinding, the swarm) ask the World about cells
# instead of keeping their own copies of the numbers.
#
# What is in the world comes from a named SCENARIO (scenarios.gd): a fixed,
# hand-made environment with its grid, start, goal, obstacles, hazards and dynamic
# obstacles. Nothing is random. The default scenario is "baseline", the plain map.
#
# This is a @tool script ONLY so that the scenario choice and the four older demo
# checkboxes can exclude each other inside the Godot editor too (the Inspector shows
# what this script does). In the editor it does nothing else: it never builds the
# layout and never spawns obstacles into the scene being edited (see
# Engine.is_editor_hint below).

const OBSTACLE_SCENE := preload("res://obstacle.tscn")
const ObstacleScript := preload("res://obstacle.gd")
const Footprints := preload("res://footprints.gd")
const Scenarios := preload("res://scenarios.gd")
const Dynamics := preload("res://dynamics.gd")
const Shape := ObstacleScript.Shape

@export var columns := 56
@export var rows := 30
@export var cell_size := 48

# Cells the robot may not enter, as (column, row). (0, 0) is the top-left cell.
# These are the SCENE's own obstacles (the default map's five squares). They belong to
# the scenarios built on the default map (baseline, corridor, bridge).
@export var blocked_cells: Array[Vector2i] = []

# Optional look for any single blocked cell, as {cell: Obstacle.Shape}. It wins over
# the shape the scenario gives. The look never changes what is blocked.
@export var obstacle_shapes: Dictionary = {}

# ---- Scenarios ----
# The environment to load. Switching it while the game runs rebuilds the layout and
# restarts the swarm. Setting it to one of the four older demo ids also ticks the
# matching checkbox below, and ticking a checkbox sets the scenario, so there is
# always exactly ONE scenario and the checkboxes never disagree with it.
@export_enum("baseline", "warehouse", "debris", "corridor", "bridge", "dynamic", "surprise", "failure", "shapes", "large", "multi_swarm") var scenario := "baseline":
    set = _set_scenario

# The older demo checkboxes, kept as shortcuts for the scenario of the same name
# (demo_corridor = "corridor", demo_bridge = "bridge", demo_shapes = "shapes",
# demo_large_map = "large"). Only ONE scenario can be on, so switching one on switches
# the others off. They are real stored properties (not just aliases) so that a scene
# saved with several of them on is resolved in one fixed way (see _enter_tree).
@export var demo_corridor := false:
    set = _set_demo_corridor
@export var demo_bridge := false:
    set = _set_demo_bridge
@export var demo_shapes := false:
    set = _set_demo_shapes
@export var demo_large_map := false:
    set = _set_demo_large_map
@export var demo_failure := false:
    set = _set_demo_failure

# A modifier of the "large" scenario, not another scenario: it walls the goal in on
# purpose, so there is a layout that no swarm can solve (the swarm must report
# NO_PATH). It does nothing while another scenario is loaded.
@export var large_map_sealed := false:
    set = _set_large_map_sealed

# The "large" scenario's grid (the other named scenarios define their own in
# scenarios.gd). 56 x 30 cells are fitted responsively into the playable viewport.
# with room for the status line below the grid.
@export var large_columns := 56
@export var large_rows := 30
@export var large_cell_size := 30
@export var large_start_cell := Vector2i(2, 15)
@export var large_goal_cell := Vector2i(53, 15)

# The old checkbox names in priority order, for a scene saved with several on (the
# first one on stays on). Maps each to its scenario id.
const DEMO_FLAGS: Array[String] = ["demo_bridge", "demo_corridor", "demo_shapes", "demo_large_map", "demo_failure"]

# The unsupported cells. Empty on the default map. Built together with
# blocked_cells, so everything reads one final layout.
var hazard_cells: Array[Vector2i] = []

# Every obstacle of the final layout, in drawing order. Each entry:
#   "shape"      Obstacle.Shape (the look)
#   "role"       what it is in the scenario ("shelf", "pillar"...), for people and tests
#   "at"         map cell of the top-left corner of its bounding box
#   "footprint"  its cells relative to "at"
#   "cells"      the same cells on the map (what it blocks)
#   "dynamic"    (only dynamic obstacles) the id of the dynamic obstacle
# blocked_cells is exactly the union of the "cells" of all obstacles, plus any
# cell a scene or a test added by hand.
var obstacles: Array[Dictionary] = []

# Problems found while building the layout (an obstacle that overlaps another, leaves
# the grid, covers the start or goal, is not one connected piece, or has a shape that
# does not fit its role). Such an obstacle is left out completely, so the drawing and
# the blocked cells still agree.
var layout_problems: Array[String] = []

# The scenario as built (see Scenarios.definition): title, expected behavior, dynamic
# obstacles. Empty before the layout is built.
var scenario_definition: Dictionary = {}

# A scenario definition to use INSTEAD of the catalog's (same format as
# Scenarios.definition). Not exported and not saved: code and tests set it before the
# World enters the tree, to try a layout or a dynamic trigger that is not in the catalog.
var custom_scenario: Dictionary = {}

# Sent when the whole layout changes while the game is running (another scenario was
# loaded). Anything holding a plan or a position, like the Swarm, restarts.
signal layout_changed

# Sent when one or more DYNAMIC obstacles changed while the layout stays the same
# otherwise (an obstacle appeared, moved or disappeared). It carries their ids. The Swarm
# reacts by checking its route.
signal dynamic_changed(ids: Array)

# Where the robot begins and where it should end up, as (column, row).
@export var start_cell := Vector2i(5, 15)
@export var goal_cell := Vector2i(50, 15)

# The blocked cells exactly as the scene defines them, before any scenario adds its own.
var _base_blocked_cells: Array[Vector2i] = []

# The grid size, start and goal exactly as the scene defines them. A scenario with its
# own grid replaces the live values above and gives these back when it is switched off.
var _base_columns := 0
var _base_rows := 0
var _base_cell_size := 0
var _base_start_cell := Vector2i.ZERO
var _base_goal_cell := Vector2i.ZERO

# The obstacle scenes this World has spawned, so they can be replaced, never doubled.
var _obstacle_nodes: Array[Node] = []
# The node of each dynamic obstacle that is currently there: {id: node}.
var _dynamic_nodes: Dictionary = {}

# True once the final blocked cells have been built.
var _layout_built := false

# How many times the final layout has been built (diagnostics and tests: loading
# a scene builds it exactly once, however the scenario or demo flags were saved).
var layout_build_count := 0

# ---- Dynamic obstacles ----
# {id: pose name} for every dynamic obstacle of the scenario.
var dynamic_poses: Dictionary = {}
# Events that already fired, as "id:event index". A key event can fire again.
var _dynamic_fired: Dictionary = {}
# Everything that changed, in order: {"id", "pose", "from", "time"}. For tests and metrics.
var dynamic_log: Array[Dictionary] = []
# How many times a due change had to wait because a Mote was in the way.
var dynamic_deferred := 0

# Initialization order (each step uses the result of the one before):
#   1. _enter_tree: resolve which scenario is wanted, take the default blocked cells
#      and grid size from the scene, build the final layout (blocked cells, hazards,
#      obstacles). It runs before any node's _ready, so the Swarm and the planner
#      always see the final set no matter where they sit in the scene tree.
#   2. _ready: spawn one obstacle scene for every obstacle of that final layout.
# Switching the scenario while the game runs repeats both steps (see _refresh_layout),
# so the obstacles and blocked_cells never disagree.
func _enter_tree() -> void:
    # A scene file can contain several scenarios at once (the editor saved a scenario
    # and ticked checkboxes, or the file was edited by hand). Resolve that here, in
    # one fixed way that does not depend on the order of the lines in the file: a
    # scenario that is not "baseline" wins, otherwise the first checkbox of
    # DEMO_FLAGS that is on.
    var wanted := scenario
    var flags_on: Array[String] = []
    for flag in DEMO_FLAGS:
        if get(flag):
            flags_on.append(flag)
    if wanted == "baseline" and not flags_on.is_empty():
        wanted = Scenarios.LEGACY_FLAGS[flags_on[0]]
    var on_count := flags_on.size() + (1 if scenario != "baseline" else 0)
    if on_count > 1 or (flags_on.size() == 1 and scenario != "baseline" and Scenarios.LEGACY_FLAGS[flags_on[0]] != scenario):
        push_warning("World: the scene has several scenarios on (scenario %s, checkboxes %s). Only one can be on: keeping %s." % [scenario, ", ".join(flags_on), wanted])
    if not Scenarios.is_known(wanted):
        push_warning("World: unknown scenario '%s', using baseline." % wanted)
        wanted = "baseline"
    _store_scenario(wanted)
    notify_property_list_changed()     # let the Inspector show the corrected values

    # In the editor, stop here: only the choice is kept consistent.
    if Engine.is_editor_hint():
        return

    if not _layout_built:
        _base_blocked_cells = blocked_cells.duplicate()
        _base_columns = columns
        _base_rows = rows
        _base_cell_size = cell_size
        _base_start_cell = start_cell
        _base_goal_cell = goal_cell
        _layout_built = true
        _build_final_blocked_cells()

func _ready() -> void:
    if Engine.is_editor_hint():
        return
    _spawn_obstacles()

    # Catch a bad scenario early instead of failing silently later.
    if not is_valid_start_cell():
        push_warning("World: start_cell %s is out of bounds or blocked." % start_cell)
    if not is_valid_goal_cell():
        push_warning("World: goal_cell %s is out of bounds or blocked." % goal_cell)
    for problem in layout_problems:
        push_warning("World: " + problem)

# True if the cell lies inside the grid.
func in_bounds(cell: Vector2i) -> bool:
    return cell.x >= 0 and cell.x < columns and cell.y >= 0 and cell.y < rows

func set_viewport_dimensions(viewport_columns: int, viewport_rows: int) -> void:
    # Presentation owns the visible cell count. This only expands/shrinks the
    # logical free-space envelope; existing scenario obstacle cells and goals are
    # deliberately left untouched, so every newly visible cell is real free world.
    var next_columns := maxi(viewport_columns, _base_columns)
    var next_rows := maxi(viewport_rows, _base_rows)
    if columns == next_columns and rows == next_rows:
        return
    columns = next_columns
    rows = next_rows
    if scenario_definition != null:
        scenario_definition["columns"] = columns
        scenario_definition["rows"] = rows

# True if the cell is listed as an obstacle.
# Out-of-bounds cells are not "blocked" here; use in_bounds() for those.
func is_blocked(cell: Vector2i) -> bool:
    return cell in blocked_cells

# The four single-cell steps, in a fixed order so results are deterministic.
const NEIGHBOR_STEPS: Array[Vector2i] = [
    Vector2i.UP,
    Vector2i.DOWN,
    Vector2i.LEFT,
    Vector2i.RIGHT
]

# True if the cell is an unsupported hazard cell (see demo_bridge).
func is_hazard(cell: Vector2i) -> bool:
    return cell in hazard_cells

# True if the world has a hazard strip, i.e. a bridge scenario is active.
func has_hazards() -> bool:
    return not hazard_cells.is_empty()

# True if a normal Mote may stand on the cell: inside the grid, not a solid
# obstacle and not a hazard. Ground cells only. FLEXIBLE and COMPACT planning,
# manual movement and the arrangement search all use this, so none of them can
# cross a hazard.
func is_free(cell: Vector2i) -> bool:
    return in_bounds(cell) and not is_blocked(cell) and not is_hazard(cell)

# ---- The bridge rule ----
# This is a deliberate 2D GRID ABSTRACTION, not a physics simulation of a
# manufactured bridge. There is no weight, balance, friction or structure. A
# hazard cell is simply "ground that does not exist", and a bridge is a rule about
# which cells a straight line of Motes may occupy (below). It is meant to make the
# swarm's decision (cross a gap by forming a line) visible and testable.
# A BRIDGE is a straight, contiguous line of Motes. `front` is the leading cell
# and the other cells trail behind it, opposite to `direction`, one Mote per
# cell. The line is valid at `front` when:
#   1. every cell is on the grid and is not a solid obstacle (hazard cells ARE
#      allowed), and
#   2. at least one Mote stands on solid ground (the anchor).
# The Motes of a straight line are side by side, so they are all connected to
# that anchor, and the Motes over hazard cells are supported by it. A gap of W
# hazard cells in a row can therefore be crossed only by a line of at least W + 1
# Motes. The swarm crosses by moving the whole line one cell at a time, and every
# step it commits is a valid line.
func bridge_line_cells(front: Vector2i, direction: Vector2i, count: int) -> Array[Vector2i]:
    var cells: Array[Vector2i] = []
    for k in count:
        cells.append(front - direction * k)
    return cells

func bridge_line_valid(front: Vector2i, direction: Vector2i, count: int) -> bool:
    var anchored := false
    for cell in bridge_line_cells(front, direction, count):
        if not in_bounds(cell) or is_blocked(cell):
            return false
        if not is_hazard(cell):
            anchored = true
    return anchored

# The free cells a group centered on `center` can spread over: every free cell
# within `radius` steps of the center, counting steps THROUGH free cells only.
# A cell on the far side of a wall is therefore not "near", even if it is close
# in a straight line. The center comes first; empty if the center is not free.
func cells_near(center: Vector2i, radius: int) -> Array[Vector2i]:
    var found: Array[Vector2i] = []
    if not is_free(center):
        return found

    var steps := {center: 0}
    found.append(center)
    var head := 0
    while head < found.size():
        var cell := found[head]
        head += 1
        if steps[cell] == radius:
            continue
        for step in NEIGHBOR_STEPS:
            var neighbor := cell + step
            if steps.has(neighbor) or not is_free(neighbor):
                continue
            steps[neighbor] = steps[cell] + 1
            found.append(neighbor)
    return found

# Walking distance: how many steps it takes to walk from `center` to every free cell within
# `max_steps` steps, going only through free cells (so around any obstacle, hazard or failed
# Mote, never through it). {cell: steps}, the center itself is 0. Empty if the center is not
# free. This is the same walk cells_near does, with the step counts kept.
func walking_distances(center: Vector2i, max_steps: int) -> Dictionary:
    var steps := {}
    if not is_free(center):
        return steps
    steps[center] = 0
    var queue: Array[Vector2i] = [center]
    var head := 0
    while head < queue.size():
        var cell := queue[head]
        head += 1
        if steps[cell] == max_steps:
            continue
        for step in NEIGHBOR_STEPS:
            var neighbor := cell + step
            if steps.has(neighbor) or not is_free(neighbor):
                continue
            steps[neighbor] = steps[cell] + 1
            queue.append(neighbor)
    return steps

# How many cells of the 3 x 3 block around `cell` (the cell itself included) a
# Mote may stand on. 9 = open ground, 3 = a 1-wide corridor. It measures how
# much room a loosely spread group has around its center.
func free_cells_around(cell: Vector2i) -> int:
    var count := 0
    for dx in range(-1, 2):
        for dy in range(-1, 2):
            if is_free(cell + Vector2i(dx, dy)):
                count += 1
    return count

# True if a group of `count` Motes can be centered on `anchor`: the center is
# free and enough free cells are near it for every Mote to have its own cell.
# Used by the swarm's moves and by the group path planner, so both agree on
# what "fits" means.
func cluster_fits(anchor: Vector2i, count: int, radius: int) -> bool:
    return cells_near(anchor, radius).size() >= count

# The robot can only start, or finish, on a cell it is allowed to occupy.
func is_valid_start_cell() -> bool:
    return is_free(start_cell)

func is_valid_goal_cell() -> bool:
    return is_free(goal_cell)

# Pixel position of the CENTER of a cell.
func cell_to_world(cell: Vector2i) -> Vector2:
    return Vector2(cell) * cell_size + Vector2(cell_size, cell_size) / 2.0

# Cell that contains a pixel position.
# floor() keeps negative positions in negative cells (they are out of bounds).
func world_to_cell(position: Vector2) -> Vector2i:
    return Vector2i((position / cell_size).floor())

# Builds the final layout from the scenario:
#   - grid size, start and goal: the scene's, or the scenario's own
#   - obstacles: the scene's cells (the default map's five squares) when the scenario is
#     built on the default map, plus the scenario's own obstacles with their footprints
#   - blocked_cells: every cell of every obstacle, each listed once
#   - hazard_cells: the scenario's unsupported cells, never on top of a solid obstacle
#   - dynamic obstacles: placed in the pose they start in
func _build_final_blocked_cells() -> void:
    layout_build_count += 1
    layout_problems = []

    var def := Scenarios.definition(scenario, _base_columns, _base_rows, large_map_sealed)
    if not custom_scenario.is_empty():
        def = custom_scenario.duplicate(true)
    elif scenario == "large":
        # The large scenario's grid can be set with the large_* exports.
        def["columns"] = large_columns
        def["rows"] = large_rows
        def["cell_size"] = large_cell_size
        def["start"] = large_start_cell
        def["goal"] = large_goal_cell
    scenario_definition = def

    if def["grid"] == "own":
        columns = def["columns"]
        rows = def["rows"]
        cell_size = def["cell_size"]
        start_cell = def["start"]
        goal_cell = def["goal"]
    else:
        columns = _base_columns
        rows = _base_rows
        cell_size = _base_cell_size
        start_cell = _base_start_cell
        goal_cell = _base_goal_cell

    var final_cells: Array[Vector2i] = []
    obstacles = []

    # The scene's own cells first, each once, as plain squares.
    if def["scene_obstacles"]:
        for cell in _base_blocked_cells:
            if not final_cells.has(cell):
                final_cells.append(cell)
                obstacles.append({
                    "shape": shape_of(cell),
                    "role": "obstacle",
                    "at": cell,
                    "footprint": Footprints.cells(Shape.SQUARE),
                    "cells": [cell] as Array[Vector2i]})

    var resolved := resolve_obstacles(def["obstacles"], final_cells)
    obstacles.append_array(resolved["obstacles"])
    layout_problems.assign(resolved["problems"])

    # Hazard cells, each once, and never on top of a solid obstacle.
    var final_hazards: Array[Vector2i] = []
    for rect in def["hazards"]:
        for x in range(rect.position.x, rect.end.x):
            for y in range(rect.position.y, rect.end.y):
                var cell := Vector2i(x, y)
                if in_bounds(cell) and not final_cells.has(cell) and not final_hazards.has(cell):
                    final_hazards.append(cell)
    hazard_cells = final_hazards

    # Dynamic obstacles start in their first pose. Every pose they can ever take must be
    # a valid place, so a change later can only fail because something is in the way.
    dynamic_poses = {}
    _dynamic_fired = {}
    _dynamic_waiting = {}
    dynamic_log = []
    dynamic_deferred = 0
    for d in def["dynamic"]:
        dynamic_poses[d["id"]] = d["initial"]
        for pose in d["poses"].keys():
            var at = d["poses"][pose]
            if at == null:
                continue
            var check_claimed: Array[Vector2i] = final_cells.duplicate()
            var test := resolve_obstacles([_dynamic_def(d, at)], check_claimed)
            if not test["problems"].is_empty():
                layout_problems.append("dynamic obstacle '%s' pose '%s': %s" % [d["id"], pose, test["problems"][0]])
        var start_at = d["poses"][d["initial"]]
        if start_at != null:
            var placed := resolve_obstacles([_dynamic_def(d, start_at)], final_cells)
            for entry in placed["obstacles"]:
                entry["dynamic"] = d["id"]
                obstacles.append(entry)
    blocked_cells = final_cells

# The obstacle definition of a dynamic obstacle standing at `at`.
func _dynamic_def(d: Dictionary, at: Vector2i) -> Dictionary:
    return {"shape": d["shape"], "at": at, "size": d["size"], "rotation": d["rotation"], "role": d["role"]}

# Turns obstacle definitions (dictionaries with "shape", "at", "size", "rotation" and
# "role") into obstacles, in order. `claimed` is the list of cells already blocked: every
# accepted obstacle's cells are appended to it. Returns {"obstacles": [...],
# "problems": [...]}. An obstacle is REJECTED, whole, and reported when:
#   - its footprint is empty (a size the shape does not support) or not one
#     connected piece,
#   - its shape does not fit its role (a shelf must be a rectangle; the "test" role
#     accepts any shape),
#   - a cell is outside the grid, or is the start or the goal cell,
#   - a cell is already claimed, so footprints can never overlap by accident.
# It uses the live grid size, start and goal.
func resolve_obstacles(defs: Array, claimed: Array[Vector2i]) -> Dictionary:
    var accepted: Array[Dictionary] = []
    var problems: Array[String] = []
    for def in defs:
        var shape_id: int = def["shape"]
        var origin: Vector2i = def["at"]
        var size: Vector2i = def.get("size", Vector2i.ONE)
        var role: String = def.get("role", "test")
        var footprint := Footprints.cells(shape_id, size, def.get("rotation", 0))
        # A single cell may be drawn differently by obstacle_shapes (a look only).
        if footprint.size() == 1 and obstacle_shapes.has(origin):
            shape_id = int(obstacle_shapes[origin])
        var label := "%s obstacle at %s" % [ObstacleScript.shape_name(shape_id), origin]
        if footprint.is_empty():
            problems.append("%s has no footprint for size %s" % [label, size])
            continue
        if not Footprints.is_one_piece(footprint):
            problems.append("%s is not one connected piece" % label)
            continue
        if not Scenarios.role_allows(role, int(def["shape"])):
            problems.append("%s: a %s cannot be a %s" % [label, role, ObstacleScript.shape_name(int(def["shape"]))])
            continue
        var cells := Footprints.placed(footprint, origin)
        var problem := ""
        for cell in cells:
            if not in_bounds(cell):
                problem = "cell %s is outside the %d x %d grid" % [cell, columns, rows]
            elif cell == start_cell or cell == goal_cell:
                problem = "cell %s is the start or goal cell" % cell
            elif claimed.has(cell):
                problem = "cell %s is already blocked by another obstacle" % cell
            if problem != "":
                break
        if problem != "":
            problems.append("%s was left out: %s" % [label, problem])
            continue
        claimed.append_array(cells)
        accepted.append({"shape": shape_id, "role": role, "at": origin, "footprint": footprint, "cells": cells})
    return {"obstacles": accepted, "problems": problems}

# ---- One scenario at a time ----
#   - The scenario is ONE value. The four older checkboxes are shortcuts: ticking one
#     sets the scenario, setting the scenario ticks the matching box and clears the
#     others, so they can never disagree.
#   - Switching scenario (in the Inspector, or while the game runs) rebuilds the layout
#     and restarts the swarm. The most recently switched one wins.
#   - While a scene is being LOADED the node is not in the tree yet. The setters then
#     only store the value, and _enter_tree resolves a conflict once.
# Each setter stores its own value (assigning a property inside its own setter does
# not call the setter again), then calls the shared code below.
var _switching_demo := false

func _set_scenario(value: String) -> void:
    if value == scenario:
        return
    if not Scenarios.is_known(value):
        push_warning("World: unknown scenario '%s'." % value)
        return
    scenario = value
    if _switching_demo or not is_inside_tree():
        return
    _store_scenario(value)
    notify_property_list_changed()     # let the Inspector show the corrected checkboxes
    _refresh_layout()

# Stores the scenario and makes the four checkboxes agree with it.
func _store_scenario(id: String) -> void:
    var before := _switching_demo
    _switching_demo = true
    scenario = id
    for flag in DEMO_FLAGS:
        set(flag, Scenarios.LEGACY_FLAGS[flag] == id)
    _switching_demo = before

func _set_demo_bridge(value: bool) -> void:
    if value == demo_bridge:
        return
    demo_bridge = value
    _checkbox_changed("bridge", value)

func _set_demo_corridor(value: bool) -> void:
    if value == demo_corridor:
        return
    demo_corridor = value
    _checkbox_changed("corridor", value)

func _set_demo_shapes(value: bool) -> void:
    if value == demo_shapes:
        return
    demo_shapes = value
    _checkbox_changed("shapes", value)

func _set_demo_large_map(value: bool) -> void:
    if value == demo_large_map:
        return
    demo_large_map = value
    _checkbox_changed("large", value)

func _set_demo_failure(value: bool) -> void:
    if value == demo_failure:
        return
    demo_failure = value
    _checkbox_changed("failure", value)

func _set_large_map_sealed(value: bool) -> void:
    if value == large_map_sealed:
        return
    large_map_sealed = value
    # Only the large scenario has anything to rebuild.
    if is_inside_tree() and scenario == "large":
        _refresh_layout()

func _checkbox_changed(id: String, value: bool) -> void:
    if _switching_demo or not is_inside_tree():
        return        # being switched by another setting, or still loading
    if value:
        if scenario != "baseline" and scenario != id:
            push_warning("World: %s and %s cannot both be on. Switching to %s." % [id, scenario, id])
        _store_scenario(id)
    elif scenario == id:
        _store_scenario("baseline")
    else:
        return
    notify_property_list_changed()
    _refresh_layout()

# Rebuilds the final layout after the scenario changed while the game runs.
# Before the World is in the tree, the normal initialization handles it.
func _refresh_layout() -> void:
    if not _layout_built:
        return
    _build_final_blocked_cells()
    if is_node_ready():
        _spawn_obstacles()
    layout_changed.emit()

# The obstacle (an entry of `obstacles`) that covers `cell`, or an empty dictionary if no
# obstacle does. A cell that is blocked but belongs to no entry was blocked by hand (code
# or a test edited blocked_cells directly), so it has no role: the sensors call it
# "unknown".
func obstacle_entry_at(cell: Vector2i) -> Dictionary:
    for entry in obstacles:
        if entry["cells"].has(cell):
            return entry
    return {}

# ---- Failed Motes (Phase 13) ----
# A Mote that has failed cannot move any more, so for everyone else it is an obstacle that
# stands where it stopped. The Swarm calls this at the moment of the failure. The cell becomes
# blocked and gets an entry in `obstacles` (role "failed_mote", no node: the dimmed Mote is
# its own drawing), so blocked_cells is still exactly the union of the obstacles, BFS and the
# arrangement search avoid it, no dynamic obstacle can land on it and the sensors report it.
func add_failed_mote(cell: Vector2i, mote_id: int) -> bool:
    if blocked_cells.has(cell) or not in_bounds(cell):
        return false
    blocked_cells.append(cell)
    obstacles.append({"shape": Shape.SQUARE, "role": "failed_mote", "at": cell,
        "footprint": Footprints.cells(Shape.SQUARE), "cells": [cell] as Array[Vector2i], "failed_mote": mote_id})
    return true

# Takes every failed-Mote cell out again (R does this, together with putting the Motes back).
func clear_failed_motes() -> void:
    for i in range(obstacles.size() - 1, -1, -1):
        if obstacles[i].has("failed_mote"):
            for cell in obstacles[i]["cells"]:
                blocked_cells.erase(cell)
            obstacles.remove_at(i)

# The ids of the Motes whose failure is registered here.
func failed_mote_ids() -> Array:
    var ids: Array = []
    for entry in obstacles:
        if entry.has("failed_mote"):
            ids.append(entry["failed_mote"])
    return ids

# The shape drawn on a single blocked cell of the scene's own obstacles. Only affects
# how the obstacle looks: a cell is blocked because it is in blocked_cells, whatever
# is drawn on it.
func shape_of(cell: Vector2i) -> int:
    if obstacle_shapes.has(cell):
        return int(obstacle_shapes[cell])
    return Shape.SQUARE

# ---- Dynamic obstacles ----
# An obstacle that can appear, move or disappear during a mission, between poses that
# were all chosen in advance (see scenarios.gd). A change is applied by set_dynamic_pose
# and only when nothing is in the way, so it can never put an obstacle on a Mote, on a
# hazard, on the start or goal, or on another obstacle. Triggers are deterministic
# (dynamics.gd). There is no random movement.

# True if the scenario has dynamic obstacles.
func has_dynamic_obstacles() -> bool:
    return not scenario_definition.get("dynamic", []).is_empty()

func _dynamic_definition(id: String) -> Dictionary:
    for d in scenario_definition.get("dynamic", []):
        if d["id"] == id:
            return d
    return {}

# The cells a dynamic obstacle covers in `pose` (empty if it is not there in that pose).
func dynamic_pose_cells(id: String, pose: String) -> Array[Vector2i]:
    var d := _dynamic_definition(id)
    var none: Array[Vector2i] = []
    if d.is_empty() or not d["poses"].has(pose) or d["poses"][pose] == null:
        return none
    return Footprints.placed(Footprints.cells(d["shape"], d["size"], d["rotation"]), d["poses"][pose])

# The cells a dynamic obstacle blocks right now.
func dynamic_current_cells(id: String) -> Array[Vector2i]:
    for entry in obstacles:
        if entry.get("dynamic", "") == id:
            return entry["cells"]
    var none: Array[Vector2i] = []
    return none

# Why `id` cannot go to `pose` right now, or "" if it can. `occupied` are the cells the
# Motes stand on or are gliding into.
func pose_blocker(id: String, pose: String, occupied: Array[Vector2i]) -> String:
    var own := dynamic_current_cells(id)
    for cell in dynamic_pose_cells(id, pose):
        if not in_bounds(cell):
            return "cell %s is outside the grid" % cell
        if is_hazard(cell):
            return "cell %s is a hazard cell" % cell
        if cell == start_cell or cell == goal_cell:
            return "cell %s is the start or goal" % cell
        if blocked_cells.has(cell) and not own.has(cell):
            return "cell %s is blocked by another obstacle" % cell
        if occupied.has(cell):
            return "a Mote is on or moving into cell %s" % cell
    return ""

# Moves the dynamic obstacle `id` to `pose` if nothing is in the way. Returns true if
# it changed. `time` is only written to the log. `announce` false lets a caller change
# several obstacles and send one dynamic_changed afterwards.
func set_dynamic_pose(id: String, pose: String, occupied: Array[Vector2i] = [], time := 0.0, announce := true) -> bool:
    var d := _dynamic_definition(id)
    if d.is_empty() or not d["poses"].has(pose) or dynamic_poses.get(id, "") == pose:
        return false
    if pose_blocker(id, pose, occupied) != "":
        return false

    # Take the old footprint out, put the new one in.
    for cell in dynamic_current_cells(id):
        blocked_cells.erase(cell)
    for i in range(obstacles.size() - 1, -1, -1):
        if obstacles[i].get("dynamic", "") == id:
            obstacles.remove_at(i)
    var from_pose: String = dynamic_poses[id]
    dynamic_poses[id] = pose
    var at = d["poses"][pose]
    if at != null:
        var footprint := Footprints.cells(d["shape"], d["size"], d["rotation"])
        var cells := Footprints.placed(footprint, at)
        blocked_cells.append_array(cells)
        obstacles.append({"shape": d["shape"], "role": d["role"], "at": at, "footprint": footprint, "cells": cells, "dynamic": id})
    dynamic_log.append({"id": id, "pose": pose, "from": from_pose, "time": time})
    _refresh_dynamic_node(id, from_pose)
    if announce and not d.get("silent", false):
        dynamic_changed.emit([id])
    return true

# Fires every dynamic event whose trigger is met (see Dynamics for the context). An
# event that is due but blocked waits and is tried again every call. Returns the ids
# that changed. Sends one dynamic_changed for the batch.
var _dynamic_waiting: Dictionary = {}

func evaluate_dynamics(context: Dictionary, occupied: Array[Vector2i]) -> Array:
    var changed: Array = []
    for d in scenario_definition.get("dynamic", []):
        var events: Array = d["events"]
        for i in events.size():
            var event: Dictionary = events[i]
            var key := "%s:%d" % [d["id"], i]
            if _dynamic_fired.has(key) and not Dynamics.repeats(event):
                continue
            var due: bool = _dynamic_waiting.has(key) or Dynamics.trigger_met(event["trigger"], context)
            if not due:
                continue
            var target := Dynamics.target_pose(d, event, dynamic_poses[d["id"]])
            if target == dynamic_poses[d["id"]]:
                _dynamic_fired[key] = true
                _dynamic_waiting.erase(key)
                continue
            if set_dynamic_pose(d["id"], target, occupied, float(context.get("time", 0.0)), false):
                _dynamic_fired[key] = true
                _dynamic_waiting.erase(key)
                # A SILENT obstacle changes the world without telling anyone: only a sensor
                # can notice it. The change is still logged and drawn.
                if not d.get("silent", false):
                    changed.append(d["id"])
            else:
                if not _dynamic_waiting.has(key):
                    dynamic_deferred += 1
                _dynamic_waiting[key] = true
    if not changed.is_empty():
        dynamic_changed.emit(changed)
    return changed

# Puts every dynamic obstacle back in the pose it starts in and forgets which events
# fired (R does this). Returns true if anything changed. Nothing can be in the way:
# the swarm is being put back at the start at the same time.
func reset_dynamics() -> bool:
    var changed := false
    _dynamic_fired = {}
    _dynamic_waiting = {}
    for d in scenario_definition.get("dynamic", []):
        if dynamic_poses.get(d["id"], "") != d["initial"]:
            if set_dynamic_pose(d["id"], d["initial"], [], 0.0, false):
                changed = true
    dynamic_log = []
    dynamic_deferred = 0
    return changed

# ---- Spawning ----
# Creates one visible obstacle (with its leftover collider) for every obstacle of
# the final layout. Any obstacle spawned earlier is removed first, so calling this
# again never leaves duplicates.
func _spawn_obstacles() -> void:
    for node in _obstacle_nodes:
        if is_instance_valid(node):
            remove_child(node)
            node.queue_free()
    _obstacle_nodes.clear()
    _dynamic_nodes.clear()

    for entry in obstacles:
        var node := _make_obstacle_node(entry)
        _obstacle_nodes.append(node)
        if entry.has("dynamic"):
            _dynamic_nodes[entry["dynamic"]] = node

func _make_obstacle_node(entry: Dictionary) -> Node:
    var obstacle := OBSTACLE_SCENE.instantiate()
    # An obstacle draws from the top-left pixel of its bounding box.
    obstacle.position = Vector2(entry["at"]) * cell_size
    obstacle.configure(entry["shape"], entry["footprint"], cell_size)
    obstacle.role = entry.get("role", "")
    add_child(obstacle)
    return obstacle

# After a dynamic obstacle changed: replace its node and highlight the change. If it
# disappeared, a fading outline (a ghost, not an obstacle) marks where it was.
func _refresh_dynamic_node(id: String, from_pose: String) -> void:
    if not is_node_ready():
        return
    if _dynamic_nodes.has(id):
        var old: Node = _dynamic_nodes[id]
        _obstacle_nodes.erase(old)
        _dynamic_nodes.erase(id)
        if is_instance_valid(old):
            remove_child(old)
            old.queue_free()
    var now: Array = obstacles.filter(func(e): return e.get("dynamic", "") == id)
    if not now.is_empty():
        var node := _make_obstacle_node(now[0])
        _obstacle_nodes.append(node)
        _dynamic_nodes[id] = node
        node.flash()
        return
    # It is gone: leave a fading outline of the pose it had.
    var d := _dynamic_definition(id)
    var was = d["poses"].get(from_pose)
    if was != null:
        var ghost := OBSTACLE_SCENE.instantiate()
        ghost.position = Vector2(was) * cell_size
        ghost.configure(d["shape"], Footprints.cells(d["shape"], d["size"], d["rotation"]), cell_size)
        ghost.ghost = true
        add_child(ghost)
        ghost.flash()
