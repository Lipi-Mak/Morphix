extends CharacterBody2D

enum MoteState {
    IDLE,
    MOVING
}

@export var radius := 14.0
@export var speed := 240.0
@export var idle_color := Color("#59E1FF")
@export var moving_color := Color("#FFD166")

var current_state: MoteState = MoteState.IDLE

# Autonomous navigation status. This is separate from IDLE/MOVING (which only
# describes the visual motion) so the colors keep their meaning.
enum NavStatus {
    NONE,          # nothing planned; manual control
    FOLLOWING,     # walking a BFS path; arrow keys are ignored
    GOAL_REACHED,  # the last BFS run finished on the goal
    NO_PATH        # the last BFS run found no route
}
var nav_status: NavStatus = NavStatus.NONE

# Emitted whenever the planned path changes so the grid can redraw it.
signal path_changed

const Pathfinder := preload("res://pathfinder.gd")

# The Mote's logical position: which grid cell it occupies.
# This is the "truth" the robot reasons about; the pixel position only follows it.
var current_cell := Vector2i.ZERO

# While MOVING, the cell we are travelling to and its pixel center.
var target_cell := Vector2i.ZERO
var target_position := Vector2.ZERO

# BFS result. `path` holds the cells still to visit AFTER plan_origin;
# path_index is the next one to walk to. plan_origin is kept for drawing.
var path: Array[Vector2i] = []
var path_index := 0
var plan_origin := Vector2i.ZERO

# Space was pressed; the plan is made at the next cell boundary, so the Mote
# never plans from a half-way position.
var navigate_requested := false

var pathfinder

# The World owns the grid size and the blocked cells.
@onready var world: Node2D = $"../World"

func _ready() -> void:
    pathfinder = Pathfinder.new(world)
    reset_to_start()

# Puts the Mote on the center of World.start_cell, IDLE, with no move pending.
# Used at startup and when the player presses R. It also cancels any
# autonomous navigation and clears the planned path.
func reset_to_start() -> void:
    current_cell = world.start_cell
    position = world.cell_to_world(current_cell)
    target_cell = current_cell
    target_position = position
    path.clear()
    path_index = 0
    nav_status = NavStatus.NONE
    navigate_requested = false
    path_changed.emit()
    _set_state(MoteState.IDLE)
    queue_redraw()

func _physics_process(delta: float) -> void:
    if Input.is_action_just_pressed("reset"):
        reset_to_start()
        return

    if Input.is_action_just_pressed("navigate") and nav_status != NavStatus.FOLLOWING:
        navigate_requested = true

    if current_state == MoteState.MOVING:
        _continue_move(delta)
    else:
        _start_next_move()

# Slides toward the target cell center at `speed` pixels per second.
# move_toward never overshoots, so the Mote lands exactly on the center.
func _continue_move(delta: float) -> void:
    position = position.move_toward(target_position, speed * delta)

    if position == target_position:
        current_cell = target_cell
        # Decide the next step right now, in the same frame. If a key is still
        # held (or a path continues) the Mote keeps gliding with no pause and
        # no one-frame color flicker. Otherwise it becomes IDLE.
        if not _start_next_move():
            _set_state(MoteState.IDLE)

# Called whenever the Mote is exactly on a cell center and may begin a move.
# Returns true if a move was started.
func _start_next_move() -> bool:
    if navigate_requested:
        navigate_requested = false
        _plan_path()

    if nav_status == NavStatus.FOLLOWING:
        return _follow_path_step()
    return _manual_step()

# ---------- Manual control ----------

# One cell in the held arrow-key direction, if that cell is free.
func _manual_step() -> bool:
    var direction := _read_direction()
    if direction == Vector2i.ZERO:
        return false
    # A rejected move (wall or boundary) just returns false: silent, no state
    # change. The Mote stays on its cell until the key is released or changed.
    return _try_move_to(current_cell + direction)

# Returns exactly one cardinal direction, or (0, 0) for no input.
# Keys are checked in a fixed priority order (up, down, left, right) and the
# first one held wins, so diagonals are impossible and the result is the same
# every time. If the winning direction is blocked, the Mote does not fall back
# to another held key.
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

# Starts a glide to `cell` if it is a legal move. Grid occupancy decides, not
# physics. Used by both manual control and path following.
func _try_move_to(cell: Vector2i) -> bool:
    if not world.in_bounds(cell):
        return false
    if world.is_blocked(cell):
        return false

    target_cell = cell
    target_position = world.cell_to_world(cell)
    _set_state(MoteState.MOVING)
    return true

# ---------- Autonomous BFS navigation ----------

# Plans a BFS path from the current cell to the goal and starts following it.
func _plan_path() -> void:
    plan_origin = current_cell
    path = pathfinder.find_path(current_cell, world.goal_cell)
    path_index = 0

    if not pathfinder.path_found:
        nav_status = NavStatus.NO_PATH
        print("BFS: NO PATH from %s to %s (%d cells explored). Mote stays put." % [
            current_cell, world.goal_cell, pathfinder.explored_count])
    elif path.is_empty():
        nav_status = NavStatus.GOAL_REACHED
        print("BFS: already at the goal %s." % world.goal_cell)
    else:
        nav_status = NavStatus.FOLLOWING
        print("BFS: path found, %d steps, %d cells explored. Following it." % [
            path.size(), pathfinder.explored_count])

    path_changed.emit()

# Moves to the next cell on the path, or finishes if the path is used up.
func _follow_path_step() -> bool:
    if path_index >= path.size():
        nav_status = NavStatus.GOAL_REACHED
        print("BFS: goal reached at %s." % current_cell)
        return false

    if not _try_move_to(path[path_index]):
        # Only possible if the world changed after planning.
        nav_status = NavStatus.NO_PATH
        print("BFS: path step %s became blocked. Navigation stopped." % path[path_index])
        return false

    path_index += 1
    return true

func _set_state(new_state: MoteState) -> void:
    if new_state != current_state:
        current_state = new_state
        queue_redraw()

func _draw() -> void:
    var current_color := idle_color

    if current_state == MoteState.MOVING:
        current_color = moving_color

    draw_circle(Vector2.ZERO, radius, current_color)

    draw_arc(
        Vector2.ZERO,
        radius + 2.0,
        0.0,
        TAU,
        32,
        Color("#BDF7FF"),
        2.0,
        true
    )