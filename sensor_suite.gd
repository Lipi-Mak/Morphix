extends RefCounted

# Simulated proximity sensors on the grid (Phase 12). This is NOT computer vision, there
# is no camera and no physics: it is a deterministic scan of grid cells, like a simple
# range finder that looks a few cells ahead.
#
# The simplified model, in plain words:
#   - ONE sensor suite sits at the swarm center. (A real swarm would have a sensor on
#     every Mote. Per-Mote sensing is left for later.)
#   - It looks along straight RAYS from that center: forward, backward, left and right,
#     relative to the way the swarm is facing, and optionally the four diagonals.
#   - Each ray reaches `sensing_range` cells (default 4, typically 3 to 5).
#   - A solid obstacle stops a ray (you cannot see through it). A hazard does not: it is
#     missing ground, so you can see past it.
#   - It reads the same grid the planner uses, but only what is inside the range. There is
#     no noise and no separate map. What it adds is WHEN and WHERE the swarm notices a
#     change: locally, with no world-change signal needed.
#   - It also looks along the swarm's planned route, the next `sensing_range` centers, to
#     tell whether the cells the swarm is about to move through are clear.
#
# Nothing here changes the world or moves a Mote. The Swarm reads the result and decides.
#
# ---- The reading (a Dictionary) ----
#   "center"    the cell the scan was taken from
#   "facing"    the direction the swarm faces (a cardinal step)
#   "range"     how far each ray reaches, in cells
#   "enabled"   always true here (a switched-off sensor produces no reading)
#   "rays"      one entry per ray, FORWARD first (see below)
#   "summary"   what is nearest, over all rays (see below)
#   "focus"     the ONE thing the status is about: {"source", "type", "distance", "role",
#               "cell", "compass"} or {} if there is none. With a route it is the first
#               route center that is blocked, or the first hazard on the route
#               (source "ROUTE", compass ""). Without a route it is what the FORWARD ray
#               hit first (source "AHEAD"). The status label shows this, so the number on
#               screen always belongs to the word next to it.
#   "route"     the route scan (see below), or {} if no route was given
#   "status"    one word for people: "SENSOR ACTIVE", "OBSTACLE DETECTED",
#               "HAZARD DETECTED" or "PATH CLEAR" ("SENSOR OFF" is set by the Swarm)
#
# A RAY has:
#   "name"              FORWARD, BACKWARD, LEFT, RIGHT, FORWARD_LEFT, FORWARD_RIGHT,
#                       BACKWARD_LEFT or BACKWARD_RIGHT
#   "step"              the grid step of one cell along the ray
#   "compass"           NORTH (up), SOUTH (down), WEST (left), EAST (right), or two of
#                       them for a diagonal
#   "next_free"         true if the very next cell is free ground
#   "free_run"          how many free ground cells in a row before the first thing that
#                       is not free ground (0 if the next cell is not free)
#   "obstacle_distance" cells to the nearest SOLID obstacle on the ray (static or
#                       dynamic), or -1 if none within range
#   "obstacle_type"     "OBSTACLE" (static), "DYNAMIC", or "NONE"
#   "obstacle_role"     what it is ("shelf", "pallet"...), "unknown" if blocked by hand
#   "obstacle_cell"     its cell, or (-1, -1)
#   "dynamic_distance"  cells to the nearest DYNAMIC obstacle, or -1 (the solid obstacle
#                       the ray hit, when that one is dynamic)
#   "hazard_distance"   cells to the nearest hazard cell, or -1
#   "hazard_cell"       its cell, or (-1, -1)
#   "edge_distance"     cells to the edge of the grid if it is within range, or -1
#   "first_hit"         {"distance", "type", "cell", "role"} for the first cell that is not
#                       free ground: type OBSTACLE, DYNAMIC, HAZARD or EDGE, or NONE
#   "blocked"           true if a solid obstacle or the grid edge is within range, so the
#                       way is blocked in that direction (a hazard alone does not count: a
#                       bridge can cross it)
#   "cells"             every scanned cell, in order: {"cell", "type", "role", "distance"}
#
# The SUMMARY has "nearest_obstacle", "nearest_hazard" and "nearest_dynamic", each
# {"distance", "direction" (ray name), "compass", "type", "role", "cell"} or {} if there is
# none, and the booleans "obstacle_detected", "hazard_detected", "dynamic_detected",
# "forward_free" (the next cell ahead is free ground) and "forward_blocked".
#
# The ROUTE scan has "checked" (route centers looked at), "blocked" (one of them is not a
# place the swarm can go), "index", "distance" (route steps to it), "cell", "type" and
# "role" of the first such center, "hazard_cells" (route centers over a hazard) and
# "hazard_distance" (route steps to the first of them, 0 if none).

const DEFAULT_RANGE := 4
const MIN_RANGE := 1
const MAX_RANGE := 8

var world: Node2D
var sensing_range := DEFAULT_RANGE
var use_diagonals := false

const NO_CELL := Vector2i(-1, -1)

func _init(p_world: Node2D, p_range := DEFAULT_RANGE, p_diagonals := false) -> void:
    world = p_world
    sensing_range = clampi(p_range, MIN_RANGE, MAX_RANGE)
    use_diagonals = p_diagonals

# The type of what is on `cell`: FREE ground, a static OBSTACLE, a DYNAMIC obstacle, a
# HAZARD, or EDGE (outside the grid). A solid obstacle wins over a hazard, like in World.
func classify(cell: Vector2i) -> Dictionary:
    if not world.in_bounds(cell):
        return {"type": "EDGE", "role": ""}
    if world.is_blocked(cell):
        var entry: Dictionary = world.obstacle_entry_at(cell)
        if entry.is_empty():
            return {"type": "OBSTACLE", "role": "unknown"}
        return {"type": "DYNAMIC" if entry.has("dynamic") else "OBSTACLE", "role": entry.get("role", "unknown")}
    if world.is_hazard(cell):
        return {"type": "HAZARD", "role": ""}
    return {"type": "FREE", "role": ""}

# The scan. `center` is the swarm center, `facing` the way it faces (any cardinal step),
# `route_ahead` the next route centers in order (empty if there is no route) and
# `allow_hazard` true while the swarm is a BRIDGE (a bridge line is allowed over hazards).
func scan(center: Vector2i, facing: Vector2i, route_ahead: Array[Vector2i] = [], allow_hazard := false) -> Dictionary:
    var forward := _cardinal(facing)
    var rays: Array[Dictionary] = []
    for definition in _ray_definitions(forward):
        rays.append(_scan_ray(center, definition["name"], definition["step"]))

    var summary := _summarize(rays)
    var route := {}
    if not route_ahead.is_empty():
        route = scan_route(route_ahead, allow_hazard)

    return {
        "center": center,
        "facing": forward,
        "range": sensing_range,
        "enabled": true,
        "rays": rays,
        "summary": summary,
        "route": route,
        "focus": _focus(rays[0], route),
        "status": _status(summary, rays[0], route)
    }

# Looks at the next `sensing_range` route centers. A center is fine if it is free
# ground, or (for a bridge) a hazard cell.
func scan_route(route_ahead: Array[Vector2i], allow_hazard := false) -> Dictionary:
    var result := {"checked": 0, "blocked": false, "index": -1, "distance": 0, "cell": NO_CELL, "type": "NONE", "role": "", "hazard_cells": 0, "hazard_distance": 0, "hazard_cell": NO_CELL}
    var count := mini(sensing_range, route_ahead.size())
    for i in count:
        var cell := route_ahead[i]
        var found := classify(cell)
        result["checked"] += 1
        if found["type"] == "HAZARD":
            result["hazard_cells"] += 1
            if result["hazard_distance"] == 0:
                result["hazard_distance"] = i + 1
                result["hazard_cell"] = cell
        var walkable: bool = found["type"] == "FREE" or (allow_hazard and found["type"] == "HAZARD")
        if not walkable and not result["blocked"]:
            result["blocked"] = true
            result["index"] = i
            result["distance"] = i + 1
            result["cell"] = cell
            result["type"] = found["type"]
            result["role"] = found["role"]
            break
    return result

# ---- internals ----

# A cardinal step from any direction vector. An unusable one means "facing right".
func _cardinal(step: Vector2i) -> Vector2i:
    if abs(step.x) + abs(step.y) == 1:
        return step
    return Vector2i.RIGHT

# The rays, FORWARD first. "Left" is the left-hand side when facing along `forward` on
# the screen (y grows downward): facing right, left is up.
func _ray_definitions(forward: Vector2i) -> Array[Dictionary]:
    var left := Vector2i(forward.y, -forward.x)
    var right := Vector2i(-forward.y, forward.x)
    var back := -forward
    var rays: Array[Dictionary] = [
        {"name": "FORWARD", "step": forward},
        {"name": "BACKWARD", "step": back},
        {"name": "LEFT", "step": left},
        {"name": "RIGHT", "step": right}]
    if use_diagonals:
        rays.append({"name": "FORWARD_LEFT", "step": forward + left})
        rays.append({"name": "FORWARD_RIGHT", "step": forward + right})
        rays.append({"name": "BACKWARD_LEFT", "step": back + left})
        rays.append({"name": "BACKWARD_RIGHT", "step": back + right})
    return rays

func _compass(step: Vector2i) -> String:
    var text := ""
    if step.y < 0: text += "NORTH"
    elif step.y > 0: text += "SOUTH"
    if step.x < 0: text += ("-" if text != "" else "") + "WEST"
    elif step.x > 0: text += ("-" if text != "" else "") + "EAST"
    return text

func _scan_ray(center: Vector2i, ray_name: String, step: Vector2i) -> Dictionary:
    var ray := {
        "name": ray_name, "step": step, "compass": _compass(step),
        "next_free": false, "free_run": 0,
        "obstacle_distance": -1, "obstacle_type": "NONE", "obstacle_role": "", "obstacle_cell": NO_CELL,
        "dynamic_distance": -1,
        "hazard_distance": -1, "hazard_cell": NO_CELL,
        "edge_distance": -1,
        "first_hit": {"distance": -1, "type": "NONE", "cell": NO_CELL, "role": ""},
        "blocked": false,
        "cells": []}
    var still_free := true
    for k in range(1, sensing_range + 1):
        var cell := center + step * k
        var found := classify(cell)
        var type: String = found["type"]
        ray["cells"].append({"cell": cell, "type": type, "role": found["role"], "distance": k})
        if k == 1:
            ray["next_free"] = type == "FREE"
        if type == "FREE":
            if still_free:
                ray["free_run"] = k
            continue
        still_free = false
        if ray["first_hit"]["type"] == "NONE":
            ray["first_hit"] = {"distance": k, "type": type, "cell": cell, "role": found["role"]}
        if type == "HAZARD":
            # missing ground does not hide what lies beyond it
            if ray["hazard_distance"] < 0:
                ray["hazard_distance"] = k
                ray["hazard_cell"] = cell
            continue
        if type == "EDGE":
            ray["edge_distance"] = k
            ray["blocked"] = true
            break
        # a solid obstacle, static or dynamic: it stops the ray
        ray["obstacle_distance"] = k
        ray["obstacle_type"] = type
        ray["obstacle_role"] = found["role"]
        ray["obstacle_cell"] = cell
        if type == "DYNAMIC":
            ray["dynamic_distance"] = k
        ray["blocked"] = true
        break
    return ray

# The nearest obstacle, hazard and dynamic obstacle over all rays. Ties go to the ray
# that comes first (FORWARD, BACKWARD, LEFT, RIGHT, then the diagonals), so the result
# never depends on anything but the grid.
func _summarize(rays: Array[Dictionary]) -> Dictionary:
    var nearest_obstacle := {}
    var nearest_hazard := {}
    var nearest_dynamic := {}
    for ray in rays:
        if ray["obstacle_distance"] > 0 and (nearest_obstacle.is_empty() or ray["obstacle_distance"] < nearest_obstacle["distance"]):
            nearest_obstacle = {"distance": ray["obstacle_distance"], "direction": ray["name"], "compass": ray["compass"],
                "type": ray["obstacle_type"], "role": ray["obstacle_role"], "cell": ray["obstacle_cell"]}
        if ray["hazard_distance"] > 0 and (nearest_hazard.is_empty() or ray["hazard_distance"] < nearest_hazard["distance"]):
            nearest_hazard = {"distance": ray["hazard_distance"], "direction": ray["name"], "compass": ray["compass"],
                "type": "HAZARD", "role": "", "cell": ray["hazard_cell"]}
        if ray["dynamic_distance"] > 0 and (nearest_dynamic.is_empty() or ray["dynamic_distance"] < nearest_dynamic["distance"]):
            nearest_dynamic = {"distance": ray["dynamic_distance"], "direction": ray["name"], "compass": ray["compass"],
                "type": "DYNAMIC", "role": ray["obstacle_role"], "cell": ray["obstacle_cell"]}
    var forward: Dictionary = rays[0]
    return {
        "nearest_obstacle": nearest_obstacle,
        "nearest_hazard": nearest_hazard,
        "nearest_dynamic": nearest_dynamic,
        "obstacle_detected": not nearest_obstacle.is_empty(),
        "hazard_detected": not nearest_hazard.is_empty(),
        "dynamic_detected": not nearest_dynamic.is_empty(),
        "forward_free": forward["next_free"],
        "forward_blocked": forward["blocked"]}

# The one thing the status is about (see "focus" in the reading format).
func _focus(forward: Dictionary, route: Dictionary) -> Dictionary:
    if not route.is_empty():
        if route["blocked"]:
            return {"source": "ROUTE", "type": route["type"], "distance": route["distance"], "role": route["role"], "cell": route["cell"], "compass": ""}
        if route["hazard_cells"] > 0:
            return {"source": "ROUTE", "type": "HAZARD", "distance": route["hazard_distance"], "role": "", "cell": route["hazard_cell"], "compass": ""}
        return {}
    if forward["obstacle_distance"] > 0:
        return {"source": "AHEAD", "type": forward["obstacle_type"], "distance": forward["obstacle_distance"], "role": forward["obstacle_role"], "cell": forward["obstacle_cell"], "compass": forward["compass"]}
    if forward["hazard_distance"] > 0:
        return {"source": "AHEAD", "type": "HAZARD", "distance": forward["hazard_distance"], "role": "", "cell": forward["hazard_cell"], "compass": forward["compass"]}
    return {}

# One word for people. With a route to follow, the route decides (the swarm is going
# along it, not straight ahead). Without one, what is straight ahead decides.
func _status(summary: Dictionary, forward: Dictionary, route: Dictionary) -> String:
    if not route.is_empty():
        if route["blocked"]:
            return "HAZARD DETECTED" if route["type"] == "HAZARD" else "OBSTACLE DETECTED"
        if route["hazard_cells"] > 0:
            return "HAZARD DETECTED"
        return "PATH CLEAR"
    if forward["obstacle_distance"] > 0:
        return "OBSTACLE DETECTED"
    if forward["hazard_distance"] > 0:
        return "HAZARD DETECTED"
    return "SENSOR ACTIVE"
