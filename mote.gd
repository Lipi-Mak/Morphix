extends Node2D

enum MoteState {
    IDLE,
    MOVING
}

@export var radius := 14.0
@export var speed := 240.0
@export var idle_color := Color("#59E1FF")
@export var moving_color := Color("#FFD166")

var current_state: MoteState = MoteState.IDLE

func _ready() -> void:
    queue_redraw()

func _physics_process(delta: float) -> void:
    var direction := Input.get_vector(
        "ui_left",
        "ui_right",
        "ui_up",
        "ui_down"
    )

    var next_state := MoteState.IDLE

    if direction != Vector2.ZERO:
        next_state = MoteState.MOVING

    if next_state != current_state:
        current_state = next_state
        queue_redraw()

    position += direction * speed * delta

    position.x = clamp(position.x, radius, 1152.0 - radius)
    position.y = clamp(position.y, radius, 648.0 - radius)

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