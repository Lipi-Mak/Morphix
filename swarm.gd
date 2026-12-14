extends Node2D

# The Swarm manager. It is the ONLY component that reads group input and decides
# group movement. Each Mote just draws itself and glides where it is told.
#
# The group is a rigid formation: one anchor cell plus a list of offsets.
# Mote i always sits at (anchor_cell + formation_offsets[i]). Moving the group
# means moving the anchor, so the shape cannot change.

const MOTE_SCENE := preload("res://mote.tscn")

# Faint line joining neighboring Motes so the group reads as one object.
const LINK_COLOR := Color(0.35, 0.88, 1.0, 0.35)
const LINK_WIDTH := 6.0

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

@onready var world: Node2D = $"../World"

func _ready() -> void:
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
# blocked, and not shared with another Mote. One bad cell rejects the whole group.
func can_place_formation_at(anchor: Vector2i) -> bool:
    var seen := {}
    for cell in formation_cells_at(anchor):
        if not world.in_bounds(cell):
            return false
        if world.is_blocked(cell):
            return false
        if seen.has(cell):
            return false
        seen[cell] = true
    return true

# ---------- Per-frame control ----------

func _physics_process(delta: float) -> void:
    if Input.is_action_just_pressed("reset"):
        reset_formation()
        return

    if Input.is_action_just_pressed("navigate"):
        # Single-Mote BFS cannot plan for a whole formation yet.
        print("Swarm: group BFS navigation is not implemented yet (planned for Phase 6). Use the arrow keys.")

    if moving:
        _advance_move(delta)
    else:
        _try_start_move()

    # Redraw the link lines while the Motes are gliding.
    if moving:
        queue_redraw()

# Puts the whole formation back at its starting arrangement, IDLE, with no
# move pending. Works even if a move is in progress.
func reset_formation() -> void:
    moving = false
    anchor_cell = world.start_cell
    pending_anchor = anchor_cell
    mote_cells = formation_cells_at(anchor_cell)
    for i in motes.size():
        motes[i].place_at(world.cell_to_world(mote_cells[i]))
    queue_redraw()

# Reads the held arrow key and, if the whole formation fits one cell over,
# starts the move for every Mote at the same time. Returns true if it started.
func _try_start_move() -> bool:
    var direction := _read_direction()
    if direction == Vector2i.ZERO:
        return false

    var next_anchor := anchor_cell + direction

    # All-or-nothing: if any Mote's target is invalid, nobody moves and no
    # state changes (silent, no error).
    if not can_place_formation_at(next_anchor):
        return false

    pending_anchor = next_anchor
    var targets := formation_cells_at(next_anchor)
    for i in motes.size():
        motes[i].begin_move_to(world.cell_to_world(targets[i]))
    moving = true
    return true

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

    # Decide the next step right now. If the key is still held the group keeps
    # gliding with no pause and no color flicker; otherwise everyone goes IDLE.
    if not _try_start_move():
        for mote in motes:
            mote.finish_move()
    queue_redraw()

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

# ---------- Drawing ----------

# Draws a link between every pair of Motes that are neighbors in the formation
# (one cell apart). Drawn on the Swarm node, so the Motes appear on top of it.
func _draw() -> void:
    for i in motes.size():
        for j in range(i + 1, motes.size()):
            var gap := formation_offsets[i] - formation_offsets[j]
            if abs(gap.x) + abs(gap.y) == 1:
                draw_line(motes[i].position, motes[j].position, LINK_COLOR, LINK_WIDTH, true)
