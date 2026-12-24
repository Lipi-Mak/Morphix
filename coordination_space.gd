extends Node2D

# A temporary view of the world for one swarm. Permanent obstacles and hazards
# remain owned by World; reservations only represent another swarm's cells.
const NEIGHBOR_STEPS: Array[Vector2i] = [
	Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT
]

var world: Node2D
var reserved: Array[Vector2i] = []

func _init(p_world: Node2D, p_reserved: Array[Vector2i] = []) -> void:
	world = p_world
	reserved = p_reserved.duplicate()

func in_bounds(cell: Vector2i) -> bool:
	return world.in_bounds(cell)

func is_blocked(cell: Vector2i) -> bool:
	return world.is_blocked(cell) or reserved.has(cell)

func is_hazard(cell: Vector2i) -> bool:
	return world.is_hazard(cell)

func is_free(cell: Vector2i) -> bool:
	return world.is_free(cell) and not reserved.has(cell)

func bridge_line_cells(front: Vector2i, direction: Vector2i, count: int) -> Array[Vector2i]:
	return world.bridge_line_cells(front, direction, count)

func bridge_line_valid(front: Vector2i, direction: Vector2i, count: int) -> bool:
	if not world.bridge_line_valid(front, direction, count):
		return false
	for cell in bridge_line_cells(front, direction, count):
		if reserved.has(cell):
			return false
	return true

func cells_near(center: Vector2i, radius: int) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	if not is_free(center):
		return found
	var steps := {center: 0}
	found.append(center)
	var head := 0
	while head < found.size():
		var cell := found[head]
		head += 1
		if steps[cell] == radius:
			continue
		for step in NEIGHBOR_STEPS:
			var neighbor := cell + step
			if steps.has(neighbor) or not is_free(neighbor):
				continue
			steps[neighbor] = steps[cell] + 1
			found.append(neighbor)
	return found

func walking_distances(center: Vector2i, max_steps: int) -> Dictionary:
	var steps := {}
	if not is_free(center):
		return steps
	steps[center] = 0
	var queue: Array[Vector2i] = [center]
	var head := 0
	while head < queue.size():
		var cell := queue[head]
		head += 1
		if steps[cell] == max_steps:
			continue
		for step in NEIGHBOR_STEPS:
			var neighbor := cell + step
			if steps.has(neighbor) or not is_free(neighbor):
				continue
			steps[neighbor] = steps[cell] + 1
			queue.append(neighbor)
	return steps

func free_cells_around(cell: Vector2i) -> int:
	var count := 0
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			if is_free(cell + Vector2i(dx, dy)):
				count += 1
	return count

func cluster_fits(anchor: Vector2i, count: int, radius: int) -> bool:
	return cells_near(anchor, radius).size() >= count
