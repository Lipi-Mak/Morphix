extends Node2D

# The World is the single source of truth for the grid layout.
# Other scripts (grid drawing, later pathfinding) ask the World about cells
# instead of keeping their own copies of the numbers.

const OBSTACLE_SCENE := preload("res://obstacle.tscn")

@export var columns := 24
@export var rows := 13
@export var cell_size := 48

# Cells the robot may not enter, as (column, row). (0, 0) is the top-left cell.
@export var blocked_cells: Array[Vector2i] = []

# Where the robot begins and where it should end up, as (column, row).
@export var start_cell := Vector2i(5, 6)
@export var goal_cell := Vector2i(20, 6)

func _ready() -> void:
    _spawn_obstacles()

    # Catch a bad scenario early instead of failing silently later.
    if not is_valid_start_cell():
        push_warning("World: start_cell %s is out of bounds or blocked." % start_cell)
    if not is_valid_goal_cell():
        push_warning("World: goal_cell %s is out of bounds or blocked." % goal_cell)

# True if the cell lies inside the grid.
func in_bounds(cell: Vector2i) -> bool:
    return cell.x >= 0 and cell.x < columns and cell.y >= 0 and cell.y < rows

# True if the cell is listed as an obstacle.
# Out-of-bounds cells are not "blocked" here; use in_bounds() for those.
func is_blocked(cell: Vector2i) -> bool:
    return cell in blocked_cells

# True if a formation (an anchor cell plus offsets) fits with its anchor at
# `anchor`: every cell in bounds, not blocked, and no two Motes in the same cell.
# Used by both the swarm's manual movement and the group path planner, so the
# two always agree on what "fits" means.
func formation_fits(anchor: Vector2i, offsets: Array[Vector2i]) -> bool:
    var seen := {}
    for offset in offsets:
        var cell := anchor + offset
        if not in_bounds(cell) or is_blocked(cell):
            return false
        if seen.has(cell):
            return false
        seen[cell] = true
    return true

# The robot can only start, or finish, on a cell it is allowed to occupy.
func is_valid_start_cell() -> bool:
    return in_bounds(start_cell) and not is_blocked(start_cell)

func is_valid_goal_cell() -> bool:
    return in_bounds(goal_cell) and not is_blocked(goal_cell)

# Pixel position of the CENTER of a cell.
func cell_to_world(cell: Vector2i) -> Vector2:
    return Vector2(cell) * cell_size + Vector2(cell_size, cell_size) / 2.0

# Cell that contains a pixel position.
# floor() keeps negative positions in negative cells (they are out of bounds).
func world_to_cell(position: Vector2) -> Vector2i:
    return Vector2i((position / cell_size).floor())

# Creates one visible obstacle (with its collider) for each blocked cell.
func _spawn_obstacles() -> void:
    for cell in blocked_cells:
        var obstacle := OBSTACLE_SCENE.instantiate()
        # obstacle.tscn draws from its top-left corner, so subtract half a cell
        # from the cell center.
        obstacle.position = cell_to_world(cell) - Vector2(cell_size, cell_size) / 2.0
        add_child(obstacle)
