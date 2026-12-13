extends Node2D

const CELL_SIZE := 48.0
const OBSTACLE_COLOR := Color("#3A465C")
const BORDER_COLOR := Color("#6B7891")

func _ready() -> void:
    queue_redraw()

func _draw() -> void:
    var obstacle_rect := Rect2(
        Vector2.ZERO,
        Vector2(CELL_SIZE, CELL_SIZE)
    )

    draw_rect(obstacle_rect, OBSTACLE_COLOR, true)
    draw_rect(obstacle_rect, BORDER_COLOR, false, 2.0)