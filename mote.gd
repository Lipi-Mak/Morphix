extends CharacterBody2D

# A single Mote: it knows how to draw itself and how to glide to a target
# pixel position. It does NOT read input and does NOT decide where to go.
# The Swarm (swarm.gd) makes every decision and tells each Mote what to do.

# FAILED (Phase 13) is appended last so the older state numbers do not change. A failed
# Mote never moves again until R: it is dimmed, outlined in red and marked with a cross.
enum MoteState {
    IDLE,
    MOVING,
    FAILED
}

@export var radius := 14.0
@export var speed := 240.0
@export var idle_color := Color("#59E1FF")
@export var moving_color := Color("#FFD166")

# How a failed Mote looks: a dull gray-blue body (so it is clearly not cyan or yellow),
# a red ring and a red cross. The red is the same one the status line uses for failures.
const FAILED_COLOR := Color("#475066")
const FAILED_MARK_COLOR := Color(1.0, 0.45, 0.45)
const GLOW_COLOR := Color(0.45, 0.88, 1.0)
# A ring that grows and fades for this long when the Mote fails, to draw the eye.
const FAIL_FLASH_SECONDS := 1.0

var current_state: MoteState = MoteState.IDLE

# Which Mote this is, counting from 0 in the order the swarm created them. It stays the
# same for the whole life of the Mote, even when others fail and the swarm's lists shrink.
var mote_id := -1

# Seconds of the failure flash still to show.
var _fail_flash_left := 0.0

# A subtle accent for this Mote's outer ring, so the Motes of a larger swarm can be
# told apart. The Swarm sets it. The fill still shows the state: cyan when
# still, yellow while moving.
var accent_color := Color("#BDF7FF")
var selected := false

# Pixel position this Mote is gliding toward while MOVING.
var target_position := Vector2.ZERO

# Seconds still to wait before this Mote starts its current glide. The Swarm sets
# a small, deterministic delay per Mote so the group does not start in lockstep.
var start_delay_left := 0.0

# Kept for the Swarm so it can be handed to the Mote once at spawn time.
var world: Node2D

# The radius and speed above were designed for a 48 px cell. On a map with smaller
# cells (demo_large_map) both shrink by the same factor, so a Mote fills the same
# part of a cell and takes the same time to cross one.
const DESIGN_CELL_SIZE := 48.0
var _cell_scale := 1.0
var _visual_time := 0.0

# Called by the Swarm right after the Mote is created.
func setup(p_world: Node2D) -> void:
    world = p_world
    set_cell_scale(world.cell_size)

# Resizes this Mote for a grid whose cells are `cell_size` px wide. The change is
# applied as a ratio, so anything the Swarm already did to `speed` is kept.
func set_cell_scale(cell_size: float) -> void:
    var new_scale := cell_size / DESIGN_CELL_SIZE
    if is_equal_approx(new_scale, _cell_scale):
        return
    var ratio := new_scale / _cell_scale
    radius *= ratio
    speed *= ratio
    _cell_scale = new_scale
    queue_redraw()

func _ready() -> void:
    set_process(true)
    queue_redraw()

# The Mote is disabled for good (until R). It stops where it is and takes no more
# commands: every command below is ignored once it has failed.
func fail() -> void:
    start_delay_left = 0.0
    target_position = position
    _fail_flash_left = FAIL_FLASH_SECONDS
    set_process(true)
    _set_state(MoteState.FAILED)
    queue_redraw()

func is_failed() -> bool:
    return current_state == MoteState.FAILED

func set_selected(value: bool) -> void:
    if selected == value:
        return
    selected = value
    queue_redraw()

func _process(delta: float) -> void:
    _visual_time += delta
    _fail_flash_left = maxf(0.0, _fail_flash_left - delta)
    queue_redraw()

# Jumps to a cell center and becomes IDLE. Cancels any glide in progress.
func place_at(cell_center: Vector2) -> void:
    if is_failed():
        return
    position = cell_center
    target_position = cell_center
    start_delay_left = 0.0
    _set_state(MoteState.IDLE)

# Starts gliding to a cell center, after waiting `start_delay` seconds. The
# Swarm has already checked the move is legal, so no validation happens here.
# The Mote counts as MOVING from the moment it is told to go.
func begin_move_to(cell_center: Vector2, start_delay: float = 0.0) -> void:
    if is_failed():
        return
    target_position = cell_center
    start_delay_left = start_delay
    _set_state(MoteState.MOVING)

# Slides toward the target at `speed` pixels per second. move_toward never
# overshoots, so the Mote lands exactly on the cell center.
# Returns true once it is on the target.
func step_move(delta: float) -> bool:
    if is_failed():
        return true
    if start_delay_left > 0.0:
        start_delay_left -= delta
        return position == target_position
    position = position.move_toward(target_position, speed * delta)
    return position == target_position

# Called by the Swarm when the group has stopped.
func finish_move() -> void:
    if is_failed():
        return
    start_delay_left = 0.0
    _set_state(MoteState.IDLE)

func _set_state(new_state: MoteState) -> void:
    if is_failed() and new_state != MoteState.FAILED:
        return          # a failed Mote stays failed
    if new_state != current_state:
        current_state = new_state
        queue_redraw()

func _draw() -> void:
    if current_state == MoteState.FAILED:
        _draw_failed()
        return

    var current_color := idle_color

    if current_state == MoteState.MOVING:
        current_color = moving_color

    var pulse := 0.5 + 0.5 * sin(_visual_time * 2.4 + float(mote_id) * 0.7)
    var glow_alpha := 0.14 + pulse * 0.08
    draw_circle(Vector2(0, radius * 0.2), radius * 0.95, Color("#071120", 0.26))
    draw_circle(Vector2.ZERO, radius * (1.58 + pulse * 0.08), Color(GLOW_COLOR, glow_alpha * 0.35))
    draw_circle(Vector2.ZERO, radius, current_color)
    draw_arc(
        Vector2.ZERO,
        radius + 2.0 * _cell_scale,
        0.0,
        TAU,
        32,
        accent_color,
        maxf(1.5, 2.0 * _cell_scale),
        true
    )
    draw_circle(Vector2(-radius * 0.28, -radius * 0.3), radius * 0.12, Color(1.0, 0.98, 0.9, 0.4))
    if selected:
        draw_arc(Vector2.ZERO, radius + 5.0 * _cell_scale, 0.0, TAU, 32, Color("#FFF1B8"), maxf(2.0, 2.5 * _cell_scale), true)

# The failed look: dull body, dimmed accent ring, a red ring and a red cross, plus a
# growing, fading ring for a moment right after the failure.
func _draw_failed() -> void:
    draw_circle(Vector2.ZERO, radius, FAILED_COLOR)
    var line := maxf(1.5, 2.0 * _cell_scale)
    draw_circle(Vector2.ZERO, radius * 1.42, Color(FAILED_MARK_COLOR, 0.13))
    draw_arc(Vector2.ZERO, radius + 2.0 * _cell_scale, 0.0, TAU, 40, FAILED_MARK_COLOR, line * 1.35, true)
    var arm := radius * 0.55
    draw_line(Vector2(-arm, -arm), Vector2(arm, arm), FAILED_MARK_COLOR, line * 1.55, true)
    draw_line(Vector2(-arm, arm), Vector2(arm, -arm), FAILED_MARK_COLOR, line * 1.55, true)
    if selected:
        draw_arc(Vector2.ZERO, radius + 5.0 * _cell_scale, 0.0, TAU, 32, Color("#FFF1B8"), maxf(2.0, 2.5 * _cell_scale), true)
    if _fail_flash_left > 0.0:
        var progress := 1.0 - _fail_flash_left / FAIL_FLASH_SECONDS
        draw_arc(Vector2.ZERO, radius * (1.4 + 1.6 * progress), 0.0, TAU, 48, Color(FAILED_MARK_COLOR, 1.0 - progress), line, true)
