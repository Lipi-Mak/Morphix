extends Node2D

const GRID_COLOR := Color("#24324A")

# Start: a faint cyan wash, since the Mote itself already marks the start.
const START_FILL := Color(0.35, 0.88, 1.0, 0.14)
# Goal: green, clearly different from the cyan Mote and yellow moving color.
const GOAL_FILL := Color(0.29, 0.87, 0.5, 0.28)
const GOAL_COLOR := Color("#4ADE80")
# Planned BFS path: violet, distinct from cyan, yellow and green.
const PATH_COLOR := Color(0.65, 0.55, 0.98, 0.8)

# Grid size comes from the World node so there is only one copy of these numbers.
@onready var world: Node2D = $"../World"
@onready var mote: Node2D = $"../Mote"

func _ready() -> void:
    # Redraw only when the Mote plans or clears a path.
    mote.path_changed.connect(queue_redraw)
    queue_redraw()

func _draw() -> void:
    # Markers are drawn first so the grid lines, Mote and obstacles sit on top.
    _draw_start_marker()
    _draw_goal_marker()
    _draw_planned_path()

    var width: float = world.columns * world.cell_size
    var height: float = world.rows * world.cell_size

    for x in range(world.columns + 1):
        var start_point := Vector2(x * world.cell_size, 0)
        var end_point := Vector2(x * world.cell_size, height)
        draw_line(start_point, end_point, GRID_COLOR, 1.0, true)

    for y in range(world.rows + 1):
        var start_point := Vector2(0, y * world.cell_size)
        var end_point := Vector2(width, y * world.cell_size)
        draw_line(start_point, end_point, GRID_COLOR, 1.0, true)

func _cell_rect(cell: Vector2i) -> Rect2:
    var size: float = world.cell_size
    return Rect2(Vector2(cell) * size, Vector2(size, size))

func _draw_start_marker() -> void:
    draw_rect(_cell_rect(world.start_cell), START_FILL, true)

func _draw_goal_marker() -> void:
    var rect := _cell_rect(world.goal_cell)
    draw_rect(rect, GOAL_FILL, true)
    draw_rect(rect.grow(-4.0), GOAL_COLOR, false, 2.0)
    # Target ring at the exact cell center.
    draw_arc(world.cell_to_world(world.goal_cell), world.cell_size * 0.22, 0.0, TAU, 32, GOAL_COLOR, 2.0, true)

# Draws the BFS route as a line through the cell centers, from where the plan
# began to the goal. Nothing is drawn when there is no path.
func _draw_planned_path() -> void:
    if mote.path.is_empty():
        return

    var points := PackedVector2Array([world.cell_to_world(mote.plan_origin)])
    for cell in mote.path:
        points.append(world.cell_to_world(cell))

    draw_polyline(points, PATH_COLOR, 4.0, true)
    for point in points:
        draw_circle(point, 4.0, PATH_COLOR)
