extends RefCounted

# Runs BFS and A* side by side on the same immutable world state. This component
# is for experiments and tests only; normal swarm navigation never calls it.
const BFS := preload("res://pathfinder.gd")
const ASTAR := preload("res://astar_pathfinder.gd")

var world: Node2D

func _init(p_world: Node2D) -> void:
	world = p_world

func compare_single(start: Vector2i, goal: Vector2i, metrics = null, scenario := "") -> Dictionary:
	var bfs := BFS.new(world)
	var astar := ASTAR.new(world)
	var bfs_result := _run_single(bfs, start, goal)
	var astar_result := _run_single(astar, start, goal)
	return _finish("SINGLE", scenario, bfs_result, astar_result, _valid_single(start, goal, bfs_result), _valid_single(start, goal, astar_result), metrics)

func compare_group(start: Vector2i, goal: Vector2i, group_size: int, cohesion_radius: int, min_open_cells := 0, metrics = null, scenario := "") -> Dictionary:
	var bfs := BFS.new(world)
	var astar := ASTAR.new(world)
	var bfs_result := _run_group(bfs, start, goal, group_size, cohesion_radius, min_open_cells)
	var astar_result := _run_group(astar, start, goal, group_size, cohesion_radius, min_open_cells)
	return _finish("FLEXIBLE" if min_open_cells > 0 else "COMPACT", scenario, bfs_result, astar_result,
		_valid_group(start, goal, group_size, cohesion_radius, min_open_cells, bfs_result),
		_valid_group(start, goal, group_size, cohesion_radius, min_open_cells, astar_result), metrics)

func compare_bridge(start_front: Vector2i, goal: Vector2i, direction: Vector2i, group_size: int, metrics = null, scenario := "") -> Dictionary:
	var bfs := BFS.new(world)
	var astar := ASTAR.new(world)
	var bfs_result := _run_bridge(bfs, start_front, goal, direction, group_size)
	var astar_result := _run_bridge(astar, start_front, goal, direction, group_size)
	return _finish("BRIDGE", scenario, bfs_result, astar_result,
		_valid_bridge(start_front, goal, direction, group_size, bfs_result),
		_valid_bridge(start_front, goal, direction, group_size, astar_result), metrics)

func _run_single(pathfinder, start: Vector2i, goal: Vector2i) -> Dictionary:
	var began := Time.get_ticks_usec()
	var path: Array[Vector2i] = pathfinder.find_path(start, goal)
	return _result(pathfinder, path, Time.get_ticks_usec() - began)

func _run_group(pathfinder, start: Vector2i, goal: Vector2i, group_size: int, cohesion_radius: int, min_open_cells: int) -> Dictionary:
	var began := Time.get_ticks_usec()
	var path: Array[Vector2i] = pathfinder.find_group_path(start, goal, group_size, cohesion_radius, min_open_cells)
	return _result(pathfinder, path, Time.get_ticks_usec() - began)

func _run_bridge(pathfinder, start_front: Vector2i, goal: Vector2i, direction: Vector2i, group_size: int) -> Dictionary:
	var began := Time.get_ticks_usec()
	var path: Array[Vector2i] = pathfinder.find_bridge_path(start_front, goal, direction, group_size)
	return _result(pathfinder, path, Time.get_ticks_usec() - began)

func _result(pathfinder, path: Array[Vector2i], elapsed_usec: int) -> Dictionary:
	return {
		"found": pathfinder.path_found,
		"path": path,
		"path_length": pathfinder.path_length,
		"explored_count": pathfinder.explored_count,
		"planning_usec": elapsed_usec}

func _finish(strategy: String, scenario: String, bfs: Dictionary, astar: Dictionary, bfs_valid: bool, astar_valid: bool, metrics) -> Dictionary:
	var comparison := {
		"scenario": scenario,
		"strategy": strategy,
		"bfs": _public_result(bfs, bfs_valid),
		"astar": _public_result(astar, astar_valid),
		"same_success": bfs["found"] == astar["found"],
		"same_path_length": not bfs["found"] or bfs["path_length"] == astar["path_length"],
		"paths_valid": bfs_valid and astar_valid,
		"fair": bfs["found"] == astar["found"] and bfs_valid and astar_valid and (not bfs["found"] or bfs["path_length"] == astar["path_length"])}
	if metrics != null:
		metrics.record_pathfinder_comparison(comparison)
	return comparison

func _public_result(result: Dictionary, valid: bool) -> Dictionary:
	return {
		"success": result["found"],
		"path_length": result["path_length"],
		"cells_explored": result["explored_count"],
		"planning_usec": result["planning_usec"],
		"path_valid": valid}

func _valid_single(start: Vector2i, goal: Vector2i, result: Dictionary) -> bool:
	if not result["found"]:
		return result["path"].is_empty()
	var current := start
	for cell in result["path"]:
		if abs(cell.x - current.x) + abs(cell.y - current.y) != 1 or not world.is_free(cell):
			return false
		current = cell
	return current == goal

func _valid_group(start: Vector2i, goal: Vector2i, group_size: int, cohesion_radius: int, min_open_cells: int, result: Dictionary) -> bool:
	if not result["found"]:
		return result["path"].is_empty()
	var current := start
	for cell in result["path"]:
		if abs(cell.x - current.x) + abs(cell.y - current.y) != 1:
			return false
		if not world.cluster_fits(cell, group_size, cohesion_radius) or world.free_cells_around(cell) < min_open_cells:
			return false
		current = cell
	return current == goal

func _valid_bridge(start_front: Vector2i, goal: Vector2i, direction: Vector2i, group_size: int, result: Dictionary) -> bool:
	if not result["found"]:
		return result["path"].is_empty()
	var current := start_front
	if not world.bridge_line_valid(current, direction, group_size):
		return false
	for front in result["path"]:
		if abs(front.x - current.x) + abs(front.y - current.y) != 1:
			return false
		if not world.bridge_line_valid(front, direction, group_size):
			return false
		current = front
	return world.bridge_line_cells(current, direction, group_size).has(goal)
