extends Node2D

const GRID_COLOR := Color("#263A58")
const GRID_MAJOR_COLOR := Color("#456185")
const BACKGROUND_COLOR := Color("#0A1427")
const LAB_LINE_COLOR := Color(0.18, 0.42, 0.68, 0.12)

# Start: a faint cyan wash, since the Mote itself already marks the start.
const START_FILL := Color(0.35, 0.88, 1.0, 0.14)
# Goal: green, clearly different from the cyan Mote and yellow moving color.
const GOAL_FILL := Color(0.29, 0.87, 0.5, 0.28)
const GOAL_COLOR := Color("#4ADE80")

# Hazard strip (demo_bridge): ground that does not exist. Dark red with hatching,
# clearly different from the gray solid obstacles.
const HAZARD_FILL := Color(0.55, 0.1, 0.14, 0.38)
const HAZARD_HATCH := Color(0.9, 0.3, 0.3, 0.45)

# Grid size comes from the World node so there is only one copy of these numbers.
@onready var world: Node2D = $"../World"
var _visual_time := 0.0

func _ready() -> void:
    # The hazard strip can change while the game runs (demo flag).
    world.layout_changed.connect(queue_redraw)
    set_process(true)
    queue_redraw()

func _process(delta: float) -> void:
    _visual_time += delta
    queue_redraw()

func _draw() -> void:
    # Markers are drawn first so the grid lines, Mote and obstacles sit on top.
    var world_size := Vector2(world.columns * world.cell_size, world.rows * world.cell_size)
    draw_rect(Rect2(Vector2.ZERO, world_size), BACKGROUND_COLOR, true)
    for band in range(1, 5):
        var inset := float(band * 7)
        draw_rect(Rect2(inset, inset, world_size.x - inset * 2.0, world_size.y - inset * 2.0), Color(LAB_LINE_COLOR, 0.12), false, 1.0)
    for y in range(2, world.rows, 4):
        var lab_y := float(y * world.cell_size + world.cell_size * 0.5)
        draw_line(Vector2(0, lab_y), Vector2(world_size.x, lab_y), LAB_LINE_COLOR, 1.0, true)
    _draw_hazard_cells()
    _draw_start_marker()
    _draw_goal_marker()

    var width: float = world.columns * world.cell_size
    var height: float = world.rows * world.cell_size

    for x in range(world.columns + 1):
        var start_point := Vector2(x * world.cell_size, 0)
        var end_point := Vector2(x * world.cell_size, height)
        var color := GRID_MAJOR_COLOR if x % 4 == 0 else GRID_COLOR
        draw_line(start_point, end_point, color, 1.5 if x % 4 == 0 else 1.0, true)

    for y in range(world.rows + 1):
        var start_point := Vector2(0, y * world.cell_size)
        var end_point := Vector2(width, y * world.cell_size)
        var color := GRID_MAJOR_COLOR if y % 4 == 0 else GRID_COLOR
        draw_line(start_point, end_point, color, 1.5 if y % 4 == 0 else 1.0, true)

# The marker insets were designed for 48 px cells and shrink on a smaller grid.
func _scale() -> float:
    return world.cell_size / 48.0

func _cell_rect(cell: Vector2i) -> Rect2:
    var size: float = world.cell_size
    return Rect2(Vector2(cell) * size, Vector2(size, size))

func _draw_start_marker() -> void:
    draw_rect(_cell_rect(world.start_cell), START_FILL, true)

func _draw_goal_marker() -> void:
    var rect := _cell_rect(world.goal_cell)
    var pulse := 0.5 + 0.5 * sin(_visual_time * 2.0)
    draw_rect(rect, GOAL_FILL, true)
    draw_rect(rect.grow(-4.0 * _scale()), GOAL_COLOR, false, 2.0)
    # Target ring at the exact cell center.
    var center: Vector2 = world.cell_to_world(world.goal_cell)
    draw_circle(center, world.cell_size * (0.34 + pulse * 0.08), Color(GOAL_COLOR, 0.13 + pulse * 0.12))
    draw_arc(center, world.cell_size * (0.22 + pulse * 0.05), 0.0, TAU, 32, GOAL_COLOR, 2.5, true)
    draw_arc(center, world.cell_size * (0.34 + pulse * 0.08), -PI * 0.25 + _visual_time * 0.45, PI * 0.6, 18, Color(GOAL_COLOR, 0.7), 2.0, true)

# Each hazard cell: a dark red wash with two diagonal hatch lines.
func _draw_hazard_cells() -> void:
    for cell in world.hazard_cells:
        var rect := _cell_rect(cell)
        draw_rect(rect, HAZARD_FILL, true)
        var inset := 6.0 * _scale()
        var a := rect.position + Vector2(inset, rect.size.y - inset)
        var b := rect.position + Vector2(rect.size.x - inset, inset)
        draw_line(a, b, HAZARD_HATCH, 2.0, true)
        draw_line(a + Vector2(0, -rect.size.y * 0.45), b + Vector2(-rect.size.x * 0.45, 0), HAZARD_HATCH, 2.0, true)
        draw_line(a + Vector2(rect.size.x * 0.45, 0), b + Vector2(0, rect.size.y * 0.45), HAZARD_HATCH, 2.0, true)
