extends CharacterBody2D

# A single Mote: it knows how to draw itself and how to glide to a target
# pixel position. It does NOT read input and does NOT decide where to go.
# The Swarm (swarm.gd) makes every decision and tells each Mote what to do.

enum MoteState {
    IDLE,
    MOVING
}

@export var radius := 14.0
@export var speed := 240.0
@export var idle_color := Color("#59E1FF")
@export var moving_color := Color("#FFD166")

var current_state: MoteState = MoteState.IDLE

# Pixel position this Mote is gliding toward while MOVING.
var target_position := Vector2.ZERO

# Seconds still to wait before this Mote starts its current glide. The Swarm sets
# a small, deterministic delay per Mote so the group does not start in lockstep.
var start_delay_left := 0.0

# Kept for the Swarm so it can be handed to the Mote once at spawn time.
var world: Node2D

# Called by the Swarm right after the Mote is created.
func setup(p_world: Node2D) -> void:
    world = p_world

func _ready() -> void:
    queue_redraw()

# Jumps to a cell center and becomes IDLE. Cancels any glide in progress.
func place_at(cell_center: Vector2) -> void:
    position = cell_center
    target_position = cell_center
    start_delay_left = 0.0
    _set_state(MoteState.IDLE)

# Starts gliding to a cell center, after waiting `start_delay` seconds. The
# Swarm has already checked the move is legal, so no validation happens here.
# The Mote counts as MOVING from the moment it is told to go.
func begin_move_to(cell_center: Vector2, start_delay: float = 0.0) -> void:
    target_position = cell_center
    start_delay_left = start_delay
    _set_state(MoteState.MOVING)

# Slides toward the target at `speed` pixels per second. move_toward never
# overshoots, so the Mote lands exactly on the cell center.
# Returns true once it is on the target.
func step_move(delta: float) -> bool:
    if start_delay_left > 0.0:
        start_delay_left -= delta
        return position == target_position
    position = position.move_toward(target_position, speed * delta)
    return position == target_position

# Called by the Swarm when the group has stopped.
func finish_move() -> void:
    start_delay_left = 0.0
    _set_state(MoteState.IDLE)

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