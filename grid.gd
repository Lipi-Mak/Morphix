extends Node2D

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
var preview_goals: Array[Vector2i] = []
var preview_goal_colors: Array[Color] = []

func _ready() -> void:
    # The hazard strip can change while the game runs (demo flag).
    world.layout_changed.connect(queue_redraw)
    set_process(true)
    queue_redraw()

func _process(delta: float) -> void:
    _visual_time += delta
    queue_redraw()

func set_preview_goals(goals: Array, colors: Array) -> void:
    preview_goals.clear()
    preview_goal_colors.clear()
    for goal in goals:
        preview_goals.append(goal)
    for color in colors:
        preview_goal_colors.append(color)
    queue_redraw()

func _draw() -> void:
    # The full-screen lattice is rendered only by presentation_background.gd.
    # This node draws logical simulation markers only; it must not add a second
    # lattice, inner fill, or frame around the 24x13 logical map.
    _draw_hazard_cells()
    _draw_start_marker()
    if preview_goals.is_empty():
        _draw_goal_marker()
    else:
        _draw_preview_goals()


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

func _draw_preview_goals() -> void:
    for index in preview_goals.size():
        var cell: Vector2i = preview_goals[index]
        if not world.in_bounds(cell):
            continue
        var color := preview_goal_colors[index] if index < preview_goal_colors.size() else GOAL_COLOR
        var rect := _cell_rect(cell)
        draw_rect(rect, Color(color, 0.14), true)
        var center: Vector2 = world.cell_to_world(cell)
        var outer: float = world.cell_size * 0.38
        var inner: float = world.cell_size * 0.20
        draw_arc(center, outer, 0.0, TAU, 32, color, 3.0, true)
        draw_arc(center, inner, 0.0, TAU, 24, Color(color, 0.85), 2.0, true)
        draw_line(center - Vector2(outer * 1.25, 0.0), center + Vector2(outer * 1.25, 0.0), Color(color, 0.75), 1.5, true)
        draw_line(center - Vector2(0.0, outer * 1.25), center + Vector2(0.0, outer * 1.25), Color(color, 0.75), 1.5, true)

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
