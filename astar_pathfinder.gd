extends RefCounted

# A* comparison planner. This mirrors Pathfinder's public API and legality rules,
# but is intentionally separate so normal Morphix missions remain BFS-driven.
#
# Deterministic tie-breaking is: lower f, then lower g, then lower row, then
# lower column, then earlier insertion order. For custom bridge goal predicates,
# the heuristic is zero because the exact acceptable front cell is not known in
# advance; this keeps the comparison admissible and fair.
const DIRECTIONS: Array[Vector2i] = [
	Vector2i.UP,
	Vector2i.DOWN,
	Vector2i.LEFT,
	Vector2i.RIGHT
]
const INF := 1_000_000_000

var world: Node2D
var path_found := false
var explored_count := 0
var path_length := 0

func _init(p_world: Node2D) -> void:
	world = p_world

func find_path(start: Vector2i, goal: Vector2i) -> Array[Vector2i]:
	return _search(start, goal, _is_free)

func find_group_path(start_anchor: Vector2i, goal_anchor: Vector2i, group_size: int, cohesion_radius: int, min_open_cells: int = 0) -> Array[Vector2i]:
	var fits := func(anchor: Vector2i) -> bool:
		return world.cluster_fits(anchor, group_size, cohesion_radius) \
			and world.free_cells_around(anchor) >= min_open_cells
	return _search(start_anchor, goal_anchor, fits)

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
		return world.bridge_line_cells(front, direction, group_size).has(goal_cell)
	route = _search(start_front, goal_cell, fits, covers_goal)
	explored_count += explored_so_far
	return route

func _search(start: Vector2i, goal: Vector2i, can_stand: Callable, is_goal: Callable = Callable()) -> Array[Vector2i]:
	path_found = false
	explored_count = 0
	path_length = 0
	var empty: Array[Vector2i] = []
	var custom_goal := is_goal.is_valid()
	if not can_stand.call(start):
		return empty
	if not custom_goal and not can_stand.call(goal):
		return empty

	var came_from := {start: start}
	var best_g := {start: 0}
	var open: Array[Dictionary] = []
	var insertion_order := 0
	_heap_push(open, _node(start, 0, _heuristic(start, goal, custom_goal), insertion_order))

	while not open.is_empty():
		var current: Dictionary = _heap_pop(open)
		var cell: Vector2i = current["cell"]
		var g: int = current["g"]
		if g != int(best_g.get(cell, INF)):
			continue
		explored_count += 1

		var reached: bool = is_goal.call(cell) if custom_goal else cell == goal
		if reached:
			path_found = true
			var found := _build_path(came_from, start, cell)
			path_length = found.size()
			return found

		for direction in DIRECTIONS:
			var neighbor := cell + direction
			if not can_stand.call(neighbor):
				continue
			var next_g := g + 1
			if next_g >= int(best_g.get(neighbor, INF)):
				continue
			best_g[neighbor] = next_g
			came_from[neighbor] = cell
			insertion_order += 1
			_heap_push(open, _node(neighbor, next_g, next_g + _heuristic(neighbor, goal, custom_goal), insertion_order))

	return empty

func _node(cell: Vector2i, g: int, f: int, order: int) -> Dictionary:
	return {"cell": cell, "g": g, "f": f, "order": order}

func _heuristic(cell: Vector2i, goal: Vector2i, custom_goal: bool) -> int:
	if custom_goal:
		return 0
	return absi(cell.x - goal.x) + absi(cell.y - goal.y)

func _comes_before(a: Dictionary, b: Dictionary) -> bool:
	var a_key := [int(a["f"]), int(a["g"]), Vector2i(a["cell"]).y, Vector2i(a["cell"]).x, int(a["order"])]
	var b_key := [int(b["f"]), int(b["g"]), Vector2i(b["cell"]).y, Vector2i(b["cell"]).x, int(b["order"])]
	for i in a_key.size():
		if a_key[i] != b_key[i]:
			return a_key[i] < b_key[i]
	return false

func _heap_push(heap: Array[Dictionary], item: Dictionary) -> void:
	heap.append(item)
	var index := heap.size() - 1
	while index > 0:
		var parent := (index - 1) / 2
		if _comes_before(heap[parent], heap[index]):
			break
		var swap := heap[parent]
		heap[parent] = heap[index]
		heap[index] = swap
		index = parent

func _heap_pop(heap: Array[Dictionary]) -> Dictionary:
	var result: Dictionary = heap[0]
	var last: Dictionary = heap.pop_back()
	if not heap.is_empty():
		heap[0] = last
		var index := 0
		while true:
			var left := index * 2 + 1
			var right := left + 1
			var smallest := index
			if left < heap.size() and _comes_before(heap[left], heap[smallest]):
				smallest = left
			if right < heap.size() and _comes_before(heap[right], heap[smallest]):
				smallest = right
			if smallest == index:
				break
			var swap := heap[index]
			heap[index] = heap[smallest]
			heap[smallest] = swap
			index = smallest
	return result

func _is_free(cell: Vector2i) -> bool:
	return world.is_free(cell)

func _build_path(came_from: Dictionary, start: Vector2i, goal: Vector2i) -> Array[Vector2i]:
	var path: Array[Vector2i] = []
	var cell := goal
	while cell != start:
		path.append(cell)
		cell = came_from[cell]
	path.reverse()
	return path
