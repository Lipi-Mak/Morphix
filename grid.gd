extends Node2D

const CELL_SIZE := 48
const COLUMNS := 24
const ROWS := 13
const GRID_COLOR := Color("#24324A")

func _ready() -> void:
    queue_redraw()

func _draw() -> void:
    for x in range(COLUMNS + 1):
        var start_point := Vector2(x * CELL_SIZE, 0)
        var end_point := Vector2(x * CELL_SIZE, ROWS * CELL_SIZE)
        draw_line(start_point, end_point, GRID_COLOR, 1.0, true)

    for y in range(ROWS + 1):
        var start_point := Vector2(0, y * CELL_SIZE)
        var end_point := Vector2(COLUMNS * CELL_SIZE, y * CELL_SIZE)
        draw_line(start_point, end_point, GRID_COLOR, 1.0, true)