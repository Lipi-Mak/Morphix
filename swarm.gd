extends Node2D

# The Swarm manager. It is the ONLY component that reads group input and decides
# group movement. Each Mote just draws itself and glides where it is told.
#
# The group is a rigid formation: one anchor cell plus a list of offsets.
# Mote i always sits at (anchor_cell + formation_offsets[i]). Moving the group
# means moving the anchor, so the shape cannot change.
#
# Control modes:
#   - Manual: hold an arrow key and the whole group walks cell by cell.
#   - Autonomous: press Space and the swarm plans a BFS route for the anchor
#     (only through anchor positions where the WHOLE formation fits) and follows it.

const MOTE_SCENE := preload("res://mote.tscn")
const Pathfinder := preload("res://pathfinder.gd")

# Faint line joining neighboring Motes so the group reads as one object.
const LINK_COLOR := Color(0.35, 0.88, 1.0, 0.35)
const LINK_WIDTH := 6.0

# Planned group route: violet, distinct from cyan, yellow and green.
const ROUTE_COLOR := Color(0.65, 0.55, 0.98, 0.8)

# Shape of the formation, as (column, row) offsets from the anchor.
# Default: a horizontal line of three. The number of offsets is the number of Motes.
@export var formation_offsets: Array[Vector2i] = [
    Vector2i(-1, 0),
    Vector2i(0, 0),
    Vector2i(1, 0)
]

var motes: Array[Node2D] = []

# Logical grid cell of each Mote (same order as `motes`). This is the truth the
# swarm reasons about; the Mote's pixel position only follows it.
var mote_cells: Array[Vector2i] = []

var anchor_cell := Vector2i.ZERO

# True while the whole group is gliding to the next anchor cell.
var moving := false
var pending_anchor := Vector2i.ZERO

# Autonomous navigation status. Separate from `moving` (which only describes
# the glide) so the IDLE/MOVING colors keep their meaning.
enum NavStatus {
    NONE,          # nothing planned; manual control
    FOLLOWING,     # walking a group BFS route; arrow keys are ignored
    GOAL_REACHED,  # the last route finished with the anchor on the goal
    NO_PATH        # the last plan found no route for the whole formation
}
var nav_status: NavStatus = NavStatus.NONE

# The group route, as ANCHOR cells. `route` holds the anchors still to visit
# AFTER `route_start`; `route_index` is the next one. route_start is kept so the
# whole route can be drawn.
var route: Array[Vector2i] = []
var route_index := 0
var route_start := Vector2i.ZERO

# Space was pressed; the plan is made at the next cell boundary so the group
# never plans from a half-way position.
var navigate_requested := false

var pathfinder

@onready var world: Node2D = $"../World"

func _ready() -> void:
    pathfinder = Pathfinder.new(world)

    if not can_place_formation_at(world.start_cell):
        push_warning("Swarm: the formation does not fit at start_cell %s (out of bounds, blocked or overlapping)." % world.start_cell)

    for offset in formation_offsets:
        var mote: Node2D = MOTE_SCENE.instantiate()
        mote.setup(world)
        add_child(mote)
        motes.append(mote)
        mote_cells.append(Vector2i.ZERO)

    reset_formation()

# ---------- Formation geometry and validation ----------

# The cells the formation would occupy if its anchor were at `anchor`.
func formation_cells_at(anchor: Vector2i) -> Array[Vector2i]:
    var cells: Array[Vector2i] = []
    for offset in formation_offsets:
        cells.append(anchor + offset)
    return cells

# True only if EVERY Mote would have a legal cell: inside the grid, not
# blocked, and not shared with another Mote. One bad cell rejects the whole
# group. The rule lives in World so the planner uses exactly the same one.
func can_place_formation_at(anchor: Vector2i) -> bool:
    return world.formation_fits(anchor, formation_offsets)

# ---------- Per-frame control ----------

func _physics_process(delta: float) -> void:
    if Input.is_action_just_pressed("reset"):
        reset_formation()
        return

    # Space is ignored while a route is already being followed.
    if Input.is_action_just_pressed("navigate") and nav_status != NavStatus.FOLLOWING:
        navigate_requested = true

    if moving:
        _advance_move(delta)
    else:
        _choose_next_move()

    # Redraw the link lines while the Motes are gliding.
    if moving:
        queue_redraw()

# Puts the whole formation back at its starting arrangement, IDLE, with no
# move pending. It also cancels group navigation and clears the route.
# Works even if a move is in progress.
func reset_formation() -> void:
    moving = false
    anchor_cell = world.start_cell
    pending_anchor = anchor_cell
    mote_cells = formation_cells_at(anchor_cell)
    for i in motes.size():
        motes[i].place_at(world.cell_to_world(mote_cells[i]))
    _clear_route()
    queue_redraw()

# Advances every Mote toward its target. The group finishes together: the
# anchor and logical cells are only updated once ALL Motes have arrived.
func _advance_move(delta: float) -> void:
    var all_arrived := true
    for mote in motes:
        if not mote.step_move(delta):
            all_arrived = false

    if not all_arrived:
        return

    anchor_cell = pending_anchor
    mote_cells = formation_cells_at(anchor_cell)
    moving = false

    # Decide the next step right now. If a key is held or the route continues,
    # the group keeps gliding with no pause and no color flicker; otherwise
    # everyone goes IDLE together.
    if not _choose_next_move():
        for mote in motes:
            mote.finish_move()
    queue_redraw()

# Called whenever the group is exactly on a cell boundary and may begin a move.
# Returns true if a move was started.
func _choose_next_move() -> bool:
    if navigate_requested:
        navigate_requested = false
        _plan_route()

    if nav_status == NavStatus.FOLLOWING:
        return _follow_route_step()
    return _manual_step()

# Starts the move of every Mote to the formation at `next_anchor`, all at the
# same time. All-or-nothing: if any Mote's target is invalid, nobody moves and
# no state changes (silent, no error).
func _start_move_to(next_anchor: Vector2i) -> bool:
    if not can_place_formation_at(next_anchor):
        return false

    pending_anchor = next_anchor
    var targets := formation_cells_at(next_anchor)
    for i in motes.size():
        motes[i].begin_move_to(world.cell_to_world(targets[i]))
    moving = true
    return true

# ---------- Manual control ----------

# One group step in the held arrow-key direction, if the whole formation fits.
func _manual_step() -> bool:
    var direction := _read_direction()
    if direction == Vector2i.ZERO:
        return false
    if not _start_move_to(anchor_cell + direction):
        return false

    # Manual driving makes any old route or status out of date.
    if nav_status != NavStatus.NONE:
        _clear_route()
        queue_redraw()
    return true

# Returns exactly one cardinal direction, or (0, 0) for no input.
# Keys are checked in a fixed priority order (up, down, left, right) and the
# first one held wins, so diagonals are impossible and the result is always the
# same. If the winning direction is blocked, the group does not fall back to
# another held key.
func _read_direction() -> Vector2i:
    if Input.is_action_pressed("ui_up"):
        return Vector2i.UP
    if Input.is_action_pressed("ui_down"):
        return Vector2i.DOWN
    if Input.is_action_pressed("ui_left"):
        return Vector2i.LEFT
    if Input.is_action_pressed("ui_right"):
        return Vector2i.RIGHT
    return Vector2i.ZERO

# ---------- Autonomous group navigation ----------

# Plans a BFS route of anchor cells from the current anchor to World.goal_cell.
# Only anchor positions where the whole formation fits are explored.
func _plan_route() -> void:
    route_start = anchor_cell
    route = pathfinder.find_group_path(anchor_cell, world.goal_cell, formation_offsets)
    route_index = 0

    if not pathfinder.path_found:
        nav_status = NavStatus.NO_PATH
        print("Swarm BFS: NO PATH from anchor %s to goal %s (%d anchor cells explored). Formation stays put." % [
            anchor_cell, world.goal_cell, pathfinder.explored_count])
    elif route.is_empty():
        nav_status = NavStatus.GOAL_REACHED
        print("Swarm BFS: GOAL REACHED, the anchor is already on the goal %s." % world.goal_cell)
    else:
        nav_status = NavStatus.FOLLOWING
        print("Swarm BFS: route found, %d steps, %d anchor cells explored. Moving the whole formation." % [
            route.size(), pathfinder.explored_count])

    queue_redraw()

# Moves the whole group to the next anchor on the route, or finishes if the
# route is used up.
func _follow_route_step() -> bool:
    if route_index >= route.size():
        nav_status = NavStatus.GOAL_REACHED
        print("Swarm BFS: GOAL REACHED at anchor %s." % anchor_cell)
        return false

    if not _start_move_to(route[route_index]):
        # Only possible if the world changed after planning.
        nav_status = NavStatus.NO_PATH
        print("Swarm BFS: route step %s no longer fits the formation. Navigation stopped." % route[route_index])
        return false

    route_index += 1
    return true

func _clear_route() -> void:
    route.clear()
    route_index = 0
    nav_status = NavStatus.NONE
    navigate_requested = false

# ---------- Drawing ----------

# Draws a link between every pair of Motes that are neighbors in the formation
# (one cell apart), then the planned group route. Drawn on the Swarm node, so
# the Motes appear on top of it and the obstacles on top of both.
func _draw() -> void:
    for i in motes.size():
        for j in range(i + 1, motes.size()):
            var gap := formation_offsets[i] - formation_offsets[j]
            if abs(gap.x) + abs(gap.y) == 1:
                draw_line(motes[i].position, motes[j].position, LINK_COLOR, LINK_WIDTH, true)

    _draw_route()

# The line follows the ANCHOR, because the whole rigid formation travels along
# it. The outlines at the end show every cell the group will occupy at the goal,
# so the plan reads as "the group goes here", not "one Mote goes here".
func _draw_route() -> void:
    if route.is_empty():
        return

    var points := PackedVector2Array([world.cell_to_world(route_start)])
    for anchor in route:
        points.append(world.cell_to_world(anchor))

    draw_polyline(points, ROUTE_COLOR, 4.0, true)
    for point in points:
        draw_circle(point, 4.0, ROUTE_COLOR)

    var size: float = world.cell_size
    for cell in formation_cells_at(route[-1]):
        var rect := Rect2(Vector2(cell) * size, Vector2(size, size)).grow(-3.0)
        draw_rect(rect, ROUTE_COLOR, false, 2.0)
