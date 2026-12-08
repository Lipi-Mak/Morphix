extends Node2D

@export var mote_color := Color("#59E1FF")
@export var radius := 14.0

func _ready() -> void:
    queue_redraw()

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