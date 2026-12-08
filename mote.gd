extends Node2D

@export var mote_color := Color("#59E1FF")
@export var radius := 14.0
@export var speed := 240.0

func _ready() -> void:
    queue_redraw()

func _physics_process(delta: float) -> void:
    var direction := Input.get_vector(
        "ui_left",
        "ui_right",
        "ui_up",
        "ui_down"
    )

    position += direction * speed * delta

    position.x = clamp(position.x, radius, 1152.0 - radius)
    position.y = clamp(position.y, radius, 648.0 - radius)

func _draw() -> void:
    draw_circle(Vector2.ZERO, radius, mote_color)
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