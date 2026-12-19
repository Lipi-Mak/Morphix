extends RefCounted

# Breadth-First Search (BFS) on the World grid.
#
# BFS explores outward from the start in rings: first all cells 1 step away,
# then 2 steps, and so on. On a grid where every step costs the same, the first
# time BFS reaches the goal it has found a SHORTEST path (fewest steps).
#
# Usage:
#   var pathfinder = Pathfinder.new(world)
#   var path = pathfinder.find_path(start_cell, goal_cell)             # one cell
#   var route = pathfinder.find_group_path(start, goal, size, radius)  # a group
#   if pathfinder.path_found: ...
#
# Group planning: the group is planned as ONE point, its center (the anchor).
# An anchor position is only walkable if the whole group can spread out around
# it (World.cluster_fits): the anchor is free and at least `size` free cells lie
# within `radius` steps. The plan therefore never sends the group somewhere too
# cramped for every Mote to have its own cell, but it does not force any
# particular shape.
#
# Result convention:
#   - path_found == true  and path not empty -> path = cells AFTER the start,
#                                               in order, ending at the goal.
#   - path_found == true  and path empty     -> start already equals goal.
#   - path_found == false                    -> no route (or start/goal invalid);
#                                               path is empty.

# Fixed neighbor order makes the search deterministic: the same world always
# gives the same path. Only the four cardinal directions; no diagonals.
const DIRECTIONS: Array[Vector2i] = [
    Vector2i.UP,
    Vector2i.DOWN,
    Vector2i.LEFT,
    Vector2i.RIGHT
]

var world: Node2D

# Results of the most recent search, kept for future metrics.
var path_found := false
# Number of cells taken off the queue and examined (includes the goal cell).
var explored_count := 0
# Number of steps in the path found (0 if there is no path, or start == goal).
# BFS reaches a cell first by the fewest steps, so this is the SHORTEST length in
# cell steps, not just any route.
var path_length := 0

func _init(p_world: Node2D) -> void:
    world = p_world

# BFS for a single cell.
func find_path(start: Vector2i, goal: Vector2i) -> Array[Vector2i]:
    return _search(start, goal, _is_free)

# BFS for a group of `group_size` Motes that stay within `cohesion_radius` steps
# of their center. `start_anchor` and `goal_anchor` are center cells. Returns the
# anchor cells AFTER the start, in order, ending at goal_anchor. Same result
# convention as find_path. `min_open_cells` is how many of the 9 cells around a
# center must be free (0 = no requirement): a loosely spread group needs room
# around its center, a compact one does not.
func find_group_path(start_anchor: Vector2i, goal_anchor: Vector2i, group_size: int, cohesion_radius: int, min_open_cells: int = 0) -> Array[Vector2i]:
    var fits := func(anchor: Vector2i) -> bool:
        return world.cluster_fits(anchor, group_size, cohesion_radius) \
            and world.free_cells_around(anchor) >= min_open_cells
    return _search(start_anchor, goal_anchor, fits)

# BFS for a BRIDGE: a straight line of `group_size` Motes pointing along
# `direction`. The search moves the line's FRONT cell. A front position is only
# walkable if the line there is valid under World.bridge_line_valid (all cells
# on the grid and not solid, and at least one Mote on solid ground), so the
# route may cross hazard cells only while the line stays anchored.
#
# The goal is a CELL the line must cover (a Mote stands on it). The search first
# looks for the nearest position where the whole line is back on solid ground
# (the crossing is finished). Only if the grid has no such position, for example
# when the line is longer than the room beyond the gap, it accepts the nearest
# valid line that covers the goal even if part of it is still over the gap.
# Returns the front cells AFTER the start, ending at the final front. Same
# result convention as find_path.
func find_bridge_path(start_front: Vector2i, goal_cell: Vector2i, direction: Vector2i, group_size: int) -> Array[Vector2i]:
    var fits := func(front: Vector2i) -> bool:
        return world.bridge_line_valid(front, direction, group_size)

    var finished := func(front: Vector2i) -> bool:
        var cells: Array[Vector2i] = world.bridge_line_cells(front, direction, group_size)
        if not cells.has(goal_cell):
            return false
        for cell in cells:
            if not world.is_free(cell):
                return false
        return true
    var route := _search(start_front, goal_cell, fits, finished)
    if path_found:
        return route

    var explored_so_far := explored_count
    var covers_goal := func(front: Vector2i) -> bool:
        var cells: Array[Vector2i] = world.bridge_line_cells(front, direction, group_size)
        return cells.has(goal_cell)
    route = _search(start_front, goal_cell, fits, covers_goal)
    explored_count += explored_so_far
    return route

# The shared BFS. `can_stand(cell)` says whether the thing being planned (one
# cell, or a whole group centered on that anchor) may occupy `cell`.
# `is_goal(cell)` is optional: when given, the search ends at the first cell that
# satisfies it (instead of one exact goal cell), and the route ends there.
func _search(start: Vector2i, goal: Vector2i, can_stand: Callable, is_goal: Callable = Callable()) -> Array[Vector2i]:
    path_found = false
    explored_count = 0
    path_length = 0

    var no_path: Array[Vector2i] = []

    # A route cannot begin or end on a position that is not allowed.
    var custom_goal := is_goal.is_valid()
    if not can_stand.call(start):
        return no_path
    if not custom_goal and not can_stand.call(goal):
        return no_path

    # came_from[cell] = the cell we stepped from to reach it.
    # It doubles as the "already visited" set, and lets us rebuild the path.
    var came_from := {start: start}

    # The queue holds cells waiting to be examined, oldest first.
    # `head` marks the next one to examine (cheaper than removing from the front).
    var queue: Array[Vector2i] = [start]
    var head := 0

    while head < queue.size():
        var cell: Vector2i = queue[head]
        head += 1
        explored_count += 1

        var reached: bool = is_goal.call(cell) if custom_goal else cell == goal
        if reached:
            path_found = true
            var found := _build_path(came_from, start, cell)
            path_length = found.size()
            return found

        for direction in DIRECTIONS:
            var neighbor := cell + direction
            if came_from.has(neighbor):
                continue
            if not can_stand.call(neighbor):
                continue
            came_from[neighbor] = cell
            queue.append(neighbor)

    # The queue ran dry without reaching the goal: it is walled off.
    return no_path

func _is_free(cell: Vector2i) -> bool:
    return world.is_free(cell)

# Walks backward from the goal to the start, then reverses.
# The start cell itself is not included.
func _build_path(came_from: Dictionary, start: Vector2i, goal: Vector2i) -> Array[Vector2i]:
    var path: Array[Vector2i] = []
    var cell := goal
    while cell != start:
        path.append(cell)
        cell = came_from[cell]
    path.reverse()
    return path
