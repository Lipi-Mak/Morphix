extends Node2D

# The World is the single source of truth for the grid layout.
# Other scripts (grid drawing, later pathfinding) ask the World about cells
# instead of keeping their own copies of the numbers.

const OBSTACLE_SCENE := preload("res://obstacle.tscn")

@export var columns := 24
@export var rows := 13
@export var cell_size := 48

# Cells the robot may not enter, as (column, row). (0, 0) is the top-left cell.
@export var blocked_cells: Array[Vector2i] = []

# Demo scenario for testing strategy selection (off by default, so the layout
# above is unchanged). When on, three solid columns (16 to 18) are added to the
# obstacles, leaving a single 1-wide corridor at row 6. A loosely spread swarm
# has no room there, a compact one does. It can be switched while the game runs.
@export var demo_corridor := false:
    set = _set_demo_corridor

# Demo scenario for the BRIDGE formation (off by default). When on, columns 16
# and 17 become a HAZARD strip over the full height: ground that does not exist.
# A hazard cell is not a solid obstacle, it is unsupported, so no normal Mote may
# stand on it (see is_free). Only a bridge line can cross it (see bridge_line_valid).
# A solid obstacle in the same cell wins. Use one demo flag at a time.
@export var demo_bridge := false:
    set = _set_demo_bridge

const DEMO_BRIDGE_COLUMNS: Array[int] = [16, 17]

# The unsupported cells. Empty on the default map. Built together with
# blocked_cells, so everything reads one final layout.
var hazard_cells: Array[Vector2i] = []

# Sent when the layout changes while the game is running (the demo flag was
# switched). Anything holding a plan or a position, like the Swarm, restarts.
signal layout_changed

const DEMO_WALL_COLUMNS: Array[int] = [16, 17, 18]
const DEMO_CORRIDOR_ROW := 6

# Where the robot begins and where it should end up, as (column, row).
@export var start_cell := Vector2i(5, 6)
@export var goal_cell := Vector2i(20, 6)

# The blocked cells exactly as the scene defines them, before the demo corridor.
var _base_blocked_cells: Array[Vector2i] = []

# The obstacle scenes this World has spawned, so they can be replaced, never doubled.
var _obstacle_nodes: Array[Node] = []

# True once the final blocked cells have been built.
var _layout_built := false

# Initialization order (each step uses the result of the one before):
#   1. _enter_tree: take the default blocked cells from the scene, add the demo
#      corridor if it is on, remove duplicates. This is the FINAL blocked_cells.
#      It runs before any node's _ready, so the Swarm and the planner always see
#      the final set no matter where they sit in the scene tree.
#   2. _ready: spawn one obstacle scene for every cell of that final set.
# Switching demo_corridor while the game runs repeats both steps (see
# _set_demo_corridor), so the obstacles and blocked_cells never disagree.
func _enter_tree() -> void:
    if not _layout_built:
        _base_blocked_cells = blocked_cells.duplicate()
        _layout_built = true
        _build_final_blocked_cells()

func _ready() -> void:
    _spawn_obstacles()

    # Catch a bad scenario early instead of failing silently later.
    if not is_valid_start_cell():
        push_warning("World: start_cell %s is out of bounds or blocked." % start_cell)
    if not is_valid_goal_cell():
        push_warning("World: goal_cell %s is out of bounds or blocked." % goal_cell)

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

# blocked_cells = the scene's cells, plus the demo corridor walls when it is on,
# with every cell listed once.
func _build_final_blocked_cells() -> void:
    var final_cells: Array[Vector2i] = []
    for cell in _base_blocked_cells:
        if not final_cells.has(cell):
            final_cells.append(cell)
    if demo_corridor:
        for cell in _demo_corridor_cells():
            if not final_cells.has(cell):
                final_cells.append(cell)
    blocked_cells = final_cells

    # Hazard cells, each once, and never on top of a solid obstacle.
    var final_hazards: Array[Vector2i] = []
    if demo_bridge:
        for cell in _demo_bridge_cells():
            if not final_cells.has(cell) and not final_hazards.has(cell):
                final_hazards.append(cell)
    hazard_cells = final_hazards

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

func _set_demo_bridge(value: bool) -> void:
    if value == demo_bridge:
        return
    demo_bridge = value
    if not _layout_built:
        return
    _build_final_blocked_cells()
    layout_changed.emit()

func _set_demo_corridor(value: bool) -> void:
    if value == demo_corridor:
        return
    demo_corridor = value
    # Before the World is in the tree the normal initialization will handle it.
    if not _layout_built:
        return
    _build_final_blocked_cells()
    if is_node_ready():
        _spawn_obstacles()
    layout_changed.emit()

# Creates one visible obstacle (with its collider) for every blocked cell. Any
# obstacle spawned earlier is removed first, so calling this again never
# leaves duplicates.
func _spawn_obstacles() -> void:
    for node in _obstacle_nodes:
        if is_instance_valid(node):
            remove_child(node)
            node.queue_free()
    _obstacle_nodes.clear()

    for cell in blocked_cells:
        var obstacle := OBSTACLE_SCENE.instantiate()
        # obstacle.tscn draws from its top-left corner, so subtract half a cell
        # from the cell center.
        obstacle.position = cell_to_world(cell) - Vector2(cell_size, cell_size) / 2.0
        add_child(obstacle)
        _obstacle_nodes.append(obstacle)
