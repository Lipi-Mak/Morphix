@tool
extends Node2D

# The World is the single source of truth for the grid layout.
# Other scripts (grid drawing, pathfinding, the swarm) ask the World about cells
# instead of keeping their own copies of the numbers.
#
# This is a @tool script ONLY so that the demo checkboxes can exclude each other
# inside the Godot editor too (the Inspector shows what this script does). In the
# editor it does nothing else: it never builds the layout and never spawns
# obstacles into the scene being edited (see Engine.is_editor_hint below).

const OBSTACLE_SCENE := preload("res://obstacle.tscn")
const ObstacleScript := preload("res://obstacle.gd")
const Footprints := preload("res://footprints.gd")
const Shape := ObstacleScript.Shape

@export var columns := 24
@export var rows := 13
@export var cell_size := 48

# Cells the robot may not enter, as (column, row). (0, 0) is the top-left cell.
@export var blocked_cells: Array[Vector2i] = []

# Optional look for any single blocked cell, as {cell: Obstacle.Shape}. It wins
# over the demo_shapes look. Cells with no entry anywhere are drawn as squares, so
# the DEFAULT map shows only plain squares. The look never changes what is blocked.
@export var obstacle_shapes: Dictionary = {}

# ---- Demo scenarios ----
# All four are OFF by default, so the default map above is unchanged. Only ONE can
# be on at a time: switching one on switches the others off (see _demo_changed).
# They can be switched while the game runs: the layout is rebuilt and the swarm
# restarts.

# Three solid wall columns (16 to 18) are added to the obstacles, leaving a single
# 1-wide corridor at row 6. A loosely spread swarm has no room there, a compact one
# does.
@export var demo_corridor := false:
    set = _set_demo_corridor

# Columns 16 and 17 become a HAZARD strip over the full height: ground that does
# not exist. A hazard cell is not a solid obstacle, it is unsupported, so no normal
# Mote may stand on it (see is_free). Only a bridge line can cross it (see
# bridge_line_valid). The corridor's solid walls would cover the same columns and
# leave nothing to cross, which is one reason only one demo can be on.
@export var demo_bridge := false:
    set = _set_demo_bridge

# A deterministic mixture of single-cell obstacle shapes (square, rectangle,
# triangle, circle, kite) around the default map's five cells. It tests that the
# swarm treats every look the same: blocked cells decide, shapes never do.
@export var demo_shapes := false:
    set = _set_demo_shapes

# A bigger map (large_columns x large_rows cells of large_cell_size pixels) with
# many MULTI-CELL obstacles. It replaces the default layout while it is on, and the
# default grid size, start and goal come back when it is switched off.
@export var demo_large_map := false:
    set = _set_demo_large_map

# A modifier of demo_large_map, not a fifth demo: it walls the goal in on purpose,
# so the large map has a layout that no swarm can solve (the swarm must report
# NO_PATH). It does nothing while demo_large_map is off.
@export var large_map_sealed := false:
    set = _set_large_map_sealed

# The large map. 32 x 20 cells of 30 px is 960 x 600 px: it fits the 1152 x 648
# window with room for the status line below the grid.
@export var large_columns := 32
@export var large_rows := 20
@export var large_cell_size := 30
@export var large_start_cell := Vector2i(2, 10)
@export var large_goal_cell := Vector2i(29, 10)

# Priority when a loaded scene has several demos on at once (the first one on
# stays on, the rest are switched off). Not related to which was switched last.
const DEMO_FLAGS: Array[String] = ["demo_bridge", "demo_corridor", "demo_shapes", "demo_large_map"]

const DEMO_BRIDGE_COLUMNS: Array[int] = [16, 17]
const DEMO_WALL_COLUMNS: Array[int] = [16, 17, 18]
const DEMO_CORRIDOR_ROW := 6

# demo_shapes: the look of each obstacle cell. The first five are the default
# map's own cells (same positions), the rest are scattered singles with room to
# walk between them. Fixed, not random.
const DEMO_SHAPE_CELLS := {
    Vector2i(10, 6): Shape.SQUARE,
    Vector2i(11, 6): Shape.RECTANGLE,
    Vector2i(12, 6): Shape.TRIANGLE,
    Vector2i(13, 6): Shape.CIRCLE,
    Vector2i(14, 6): Shape.QUADRILATERAL,
    Vector2i(3, 2): Shape.TRIANGLE,
    Vector2i(6, 3): Shape.CIRCLE,
    Vector2i(8, 1): Shape.SQUARE,
    Vector2i(12, 2): Shape.QUADRILATERAL,
    Vector2i(15, 3): Shape.RECTANGLE,
    Vector2i(18, 2): Shape.TRIANGLE,
    Vector2i(21, 3): Shape.CIRCLE,
    Vector2i(4, 9): Shape.RECTANGLE,
    Vector2i(7, 10): Shape.QUADRILATERAL,
    Vector2i(10, 9): Shape.CIRCLE,
    Vector2i(13, 10): Shape.TRIANGLE,
    Vector2i(16, 8): Shape.SQUARE,
    Vector2i(19, 10): Shape.QUADRILATERAL,
    Vector2i(22, 9): Shape.RECTANGLE
}

# demo_large_map: the obstacles. Each has a shape, the map cell of the top-left
# corner of its bounding box ("at"), the size before rotating, and a number of
# quarter turns. The cells it blocks come from footprints.gd. Snaking route: the
# first barrier (kite, irregular blob, square) leaves a gap at the bottom, the
# second (squares, triangle, rectangle, disk) leaves one at the top.
const LARGE_OBSTACLES: Array[Dictionary] = [
    # west, around the start
    {"shape": Shape.L_SHAPE, "at": Vector2i(2, 3), "size": Vector2i(3, 3), "rotation": 2},
    {"shape": Shape.RECTANGLE, "at": Vector2i(2, 15), "size": Vector2i(3, 2), "rotation": 0},
    {"shape": Shape.SQUARE, "at": Vector2i(6, 17), "size": Vector2i(2, 2), "rotation": 0},
    {"shape": Shape.TRIANGLE, "at": Vector2i(5, 6), "size": Vector2i(3, 3), "rotation": 1},
    # first barrier
    {"shape": Shape.QUADRILATERAL, "at": Vector2i(10, 0), "size": Vector2i(4, 6), "rotation": 0},
    {"shape": Shape.IRREGULAR, "at": Vector2i(10, 6), "size": Vector2i(5, 5), "rotation": 0},
    {"shape": Shape.SQUARE, "at": Vector2i(11, 11), "size": Vector2i(2, 2), "rotation": 0},
    # middle
    {"shape": Shape.RECTANGLE, "at": Vector2i(16, 13), "size": Vector2i(2, 3), "rotation": 0},
    {"shape": Shape.TRIANGLE, "at": Vector2i(14, 16), "size": Vector2i(4, 4), "rotation": 0},
    {"shape": Shape.L_SHAPE, "at": Vector2i(15, 2), "size": Vector2i(3, 3), "rotation": 3},
    {"shape": Shape.SQUARE, "at": Vector2i(17, 8), "size": Vector2i(2, 2), "rotation": 0},
    # second barrier
    {"shape": Shape.SQUARE, "at": Vector2i(21, 7), "size": Vector2i(2, 2), "rotation": 0},
    {"shape": Shape.TRIANGLE, "at": Vector2i(20, 9), "size": Vector2i(4, 4), "rotation": 3},
    {"shape": Shape.RECTANGLE, "at": Vector2i(21, 13), "size": Vector2i(3, 2), "rotation": 0},
    {"shape": Shape.CIRCLE, "at": Vector2i(19, 15), "size": Vector2i(5, 5), "rotation": 0},
    # east, around the goal
    {"shape": Shape.RECTANGLE, "at": Vector2i(26, 4), "size": Vector2i(2, 3), "rotation": 1},
    {"shape": Shape.SQUARE, "at": Vector2i(27, 14), "size": Vector2i(3, 3), "rotation": 0},
    {"shape": Shape.TRIANGLE, "at": Vector2i(26, 0), "size": Vector2i(3, 3), "rotation": 2},
    {"shape": Shape.L_SHAPE, "at": Vector2i(25, 17), "size": Vector2i(3, 3), "rotation": 1}
]

# Added to the large map by large_map_sealed: three bars that close a box around
# the goal (the right side of the box is the edge of the grid).
const LARGE_SEALING_OBSTACLES: Array[Dictionary] = [
    {"shape": Shape.RECTANGLE, "at": Vector2i(27, 8), "size": Vector2i(5, 1), "rotation": 0},
    {"shape": Shape.RECTANGLE, "at": Vector2i(27, 12), "size": Vector2i(5, 1), "rotation": 0},
    {"shape": Shape.RECTANGLE, "at": Vector2i(27, 9), "size": Vector2i(1, 3), "rotation": 0}
]

# The unsupported cells. Empty on the default map. Built together with
# blocked_cells, so everything reads one final layout.
var hazard_cells: Array[Vector2i] = []

# Every obstacle of the final layout, in drawing order. Each entry:
#   "shape"      Obstacle.Shape (the look)
#   "at"         map cell of the top-left corner of its bounding box
#   "footprint"  its cells relative to "at"
#   "cells"      the same cells on the map (what it blocks)
# blocked_cells is exactly the union of the "cells" of all obstacles, plus any
# cell a scene or a test added by hand.
var obstacles: Array[Dictionary] = []

# Problems found while building the layout (an obstacle that overlaps another, leaves
# the grid, covers the start or goal, or is not one connected piece). Such an
# obstacle is left out completely, so the drawing and the blocked cells still agree.
var layout_problems: Array[String] = []

# Sent when the layout changes while the game is running (a demo flag was
# switched). Anything holding a plan or a position, like the Swarm, restarts.
signal layout_changed

# Where the robot begins and where it should end up, as (column, row).
@export var start_cell := Vector2i(5, 6)
@export var goal_cell := Vector2i(20, 6)

# The blocked cells exactly as the scene defines them, before any demo adds its own.
var _base_blocked_cells: Array[Vector2i] = []

# The grid size, start and goal exactly as the scene defines them. The large map
# replaces the live values above and gives these back when it is switched off.
var _base_columns := 0
var _base_rows := 0
var _base_cell_size := 0
var _base_start_cell := Vector2i.ZERO
var _base_goal_cell := Vector2i.ZERO

# The obstacle scenes this World has spawned, so they can be replaced, never doubled.
var _obstacle_nodes: Array[Node] = []

# True once the final blocked cells have been built.
var _layout_built := false

# How many times the final layout has been built (diagnostics and tests: loading
# a scene builds it exactly once, however the demo flags were saved).
var layout_build_count := 0

# Initialization order (each step uses the result of the one before):
#   1. _enter_tree: take the default blocked cells and grid size from the scene,
#      add what the active demo adds, remove duplicates. This is the FINAL layout.
#      It runs before any node's _ready, so the Swarm and the planner always see
#      the final set no matter where they sit in the scene tree.
#   2. _ready: spawn one obstacle scene for every obstacle of that final layout.
# Switching a demo while the game runs repeats both steps (see _refresh_layout), so
# the obstacles and blocked_cells never disagree.
func _enter_tree() -> void:
    # A scene file can contain several demo flags as true (the editor saved them
    # while one was ticked, or the file was edited by hand). Resolve that here, in
    # one fixed way that does not depend on the order of the lines in the file:
    # the first flag of DEMO_FLAGS that is on stays on, the others are turned off.
    var on: Array[String] = []
    for flag in DEMO_FLAGS:
        if get(flag):
            on.append(flag)
    if on.size() > 1:
        push_warning("World: the scene has several demos on (%s). Only one can be on: keeping %s." % [", ".join(on), on[0]])
        _switching_demo = true
        for flag in on.slice(1):
            set(flag, false)
        _switching_demo = false
        notify_property_list_changed()     # let the Inspector show the corrected values

    # In the editor, stop here: only the flags are kept consistent.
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

# Builds the final layout:
#   - grid size, start and goal: the scene's, or the large map's
#   - obstacles: the scene's cells (plus the corridor walls or the demo_shapes cells)
#     as single-cell obstacles, or the large map's multi-cell obstacles
#   - blocked_cells: every cell of every obstacle, each listed once
#   - hazard_cells: the bridge strip, never on top of a solid obstacle
func _build_final_blocked_cells() -> void:
    layout_build_count += 1
    layout_problems = []

    if demo_large_map:
        columns = large_columns
        rows = large_rows
        cell_size = large_cell_size
        start_cell = large_start_cell
        goal_cell = large_goal_cell
    else:
        columns = _base_columns
        rows = _base_rows
        cell_size = _base_cell_size
        start_cell = _base_start_cell
        goal_cell = _base_goal_cell

    var final_cells: Array[Vector2i] = []
    obstacles = []
    if demo_large_map:
        var defs: Array = LARGE_OBSTACLES.duplicate()
        if large_map_sealed:
            defs.append_array(LARGE_SEALING_OBSTACLES)
        var resolved := resolve_obstacles(defs, final_cells)
        obstacles.assign(resolved["obstacles"])
        layout_problems.assign(resolved["problems"])
    else:
        var singles: Array[Vector2i] = _base_blocked_cells.duplicate()
        if demo_corridor:
            singles.append_array(_demo_corridor_cells())
        if demo_shapes:
            singles.append_array(DEMO_SHAPE_CELLS.keys())
        for cell in singles:
            if not final_cells.has(cell):
                final_cells.append(cell)
                obstacles.append({
                    "shape": shape_of(cell),
                    "at": cell,
                    "footprint": Footprints.cells(Shape.SQUARE),
                    "cells": [cell] as Array[Vector2i]})
    blocked_cells = final_cells

    # Hazard cells, each once, and never on top of a solid obstacle.
    var final_hazards: Array[Vector2i] = []
    if demo_bridge:
        for cell in _demo_bridge_cells():
            if not final_cells.has(cell) and not final_hazards.has(cell):
                final_hazards.append(cell)
    hazard_cells = final_hazards

# Turns obstacle definitions (dictionaries with "shape", "at", "size", "rotation")
# into obstacles, in order. `claimed` is the list of cells already blocked: every
# accepted obstacle's cells are appended to it. Returns {"obstacles": [...],
# "problems": [...]}. An obstacle is REJECTED, whole, and reported when:
#   - its footprint is empty (a size the shape does not support) or not one
#     connected piece,
#   - a cell is outside the grid, or is the start or the goal cell,
#   - a cell is already claimed, so footprints can never overlap by accident.
# It uses the live grid size, start and goal.
func resolve_obstacles(defs: Array, claimed: Array[Vector2i]) -> Dictionary:
    var accepted: Array[Dictionary] = []
    var problems: Array[String] = []
    for def in defs:
        var shape_id: int = def["shape"]
        var origin: Vector2i = def["at"]
        var footprint := Footprints.cells(shape_id, def.get("size", Vector2i.ONE), def.get("rotation", 0))
        var label := "%s obstacle at %s" % [ObstacleScript.shape_name(shape_id), origin]
        if footprint.is_empty():
            problems.append("%s has no footprint for size %s" % [label, def.get("size", Vector2i.ONE)])
            continue
        if not Footprints.is_one_piece(footprint):
            problems.append("%s is not one connected piece" % label)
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
        accepted.append({"shape": shape_id, "at": origin, "footprint": footprint, "cells": cells})
    return {"obstacles": accepted, "problems": problems}

# The wall columns, with the corridor row left open.
func _demo_corridor_cells() -> Array[Vector2i]:
    var cells: Array[Vector2i] = []
    for column in DEMO_WALL_COLUMNS:
        for row in rows:
            if row != DEMO_CORRIDOR_ROW:
                cells.append(Vector2i(column, row))
    return cells

# The hazard strip: every row of the demo columns.
func _demo_bridge_cells() -> Array[Vector2i]:
    var cells: Array[Vector2i] = []
    for column in DEMO_BRIDGE_COLUMNS:
        for row in rows:
            cells.append(Vector2i(column, row))
    return cells

# ---- One demo at a time ----
#   - Switching one on (in the Inspector, or while the game runs) switches every
#     other one off. The most recently switched-on demo wins.
#   - While a scene is being LOADED the node is not in the tree yet. The setters
#     then only store the value, and _enter_tree resolves a conflict once.
# Each setter stores its own value (assigning a property inside its own setter does
# not call the setter again), then calls _demo_changed.
var _switching_demo := false

func _set_demo_bridge(value: bool) -> void:
    if value == demo_bridge:
        return
    demo_bridge = value
    _demo_changed("demo_bridge", value)

func _set_demo_corridor(value: bool) -> void:
    if value == demo_corridor:
        return
    demo_corridor = value
    _demo_changed("demo_corridor", value)

func _set_demo_shapes(value: bool) -> void:
    if value == demo_shapes:
        return
    demo_shapes = value
    _demo_changed("demo_shapes", value)

func _set_demo_large_map(value: bool) -> void:
    if value == demo_large_map:
        return
    demo_large_map = value
    _demo_changed("demo_large_map", value)

func _set_large_map_sealed(value: bool) -> void:
    if value == large_map_sealed:
        return
    large_map_sealed = value
    # Only the large map has anything to rebuild.
    if is_inside_tree() and demo_large_map:
        _refresh_layout()

func _demo_changed(flag: String, value: bool) -> void:
    if _switching_demo or not is_inside_tree():
        return        # being switched off by another demo, or still loading
    if value:
        _switching_demo = true
        for other in DEMO_FLAGS:
            if other != flag and get(other):
                push_warning("World: %s and %s cannot both be on. Turning %s off." % [flag, other, other])
                set(other, false)
        _switching_demo = false
        notify_property_list_changed()     # let the Inspector show the corrected values
    _refresh_layout()

# Rebuilds the final layout after a demo flag changed while the game runs.
# Before the World is in the tree, the normal initialization handles it.
func _refresh_layout() -> void:
    if not _layout_built:
        return
    _build_final_blocked_cells()
    if is_node_ready():
        _spawn_obstacles()
    layout_changed.emit()

# The shape drawn on a single blocked cell. Only affects how the obstacle looks:
# a cell is blocked because it is in blocked_cells, whatever is drawn on it.
func shape_of(cell: Vector2i) -> int:
    if obstacle_shapes.has(cell):
        return int(obstacle_shapes[cell])
    if demo_shapes and DEMO_SHAPE_CELLS.has(cell):
        return int(DEMO_SHAPE_CELLS[cell])
    return Shape.SQUARE

# Creates one visible obstacle (with its leftover collider) for every obstacle of
# the final layout. Any obstacle spawned earlier is removed first, so calling this
# again never leaves duplicates.
func _spawn_obstacles() -> void:
    for node in _obstacle_nodes:
        if is_instance_valid(node):
            remove_child(node)
            node.queue_free()
    _obstacle_nodes.clear()

    for entry in obstacles:
        var obstacle := OBSTACLE_SCENE.instantiate()
        # An obstacle draws from the top-left pixel of its bounding box.
        obstacle.position = Vector2(entry["at"]) * cell_size
        obstacle.configure(entry["shape"], entry["footprint"], cell_size)
        add_child(obstacle)
        _obstacle_nodes.append(obstacle)
