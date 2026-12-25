extends RefCounted

# The scenario catalog: every named environment Morphix can load, as plain data.
# Nothing here is random. A scenario says WHAT the world is (grid, start, goal,
# obstacles, hazards, dynamic obstacles) and WHAT SHOULD HAPPEN ("expected"), so a
# test can check the second against the first. World builds the layout from it.
#
# Two kinds:
#   "named"  an intentional environment. Each obstacle has a ROLE (a shelf, a pillar,
#            rubble...) and its shape follows the role (see ROLE_SHAPES). No shape is
#            assigned by chance.
#   "test"   a fixed robustness layout (the Phase 10 demos). Shapes are assigned freely
#            on purpose, to check that the swarm treats every look the same.
#
# An obstacle is {"shape", "at", "size", "rotation", "role"}: "at" is the top-left cell
# of its bounding box and "size" its size before turning (footprints.gd turns it into
# cells). "size" defaults to one cell. Hazard cells are rectangles of cells.
#
# "expected" says what a mission should do, so a test can check the scenario's
# promise. Keys: "outcome" (SUCCESS, NO_PATH or STALLED), "strategy" (the strategy the
# mission starts with), "final_formation" (after a bridge), "replans" (how many times
# the swarm plans again), "replacement" (the strategy after the first replan) and
# "exceptions": {swarm size: keys that differ for that size}.
#
# A scenario can also schedule MOTE FAILURES (Phase 13): "failures" is a list of
# {"mote": which, "trigger": a trigger as above}. "mote" is the id of the Mote to disable
# (0, 1, 2... in the order the swarm created them), or "next" for the active Mote with the
# lowest id. If the Mote named is already failed, the next active one after it takes its
# place, so the choice never depends on anything but the ids. A time, waypoint or region
# event fires once. A failure only happens when every Mote is on a cell center (never mid-glide).
# Scheduled failures are limited to the scenarios that list them (only "failure" does). The F key
# is NOT a scenario event: pressing F during a mission fails the next active Mote in EVERY scenario
# (see swarm.gd), so no scenario needs to list it.
#
# A dynamic obstacle can be SILENT ("silent": true): when it changes, the world does NOT tell
# anyone. Only the swarm's own sensors can notice it (Phase 12). Its change is still drawn,
# and still logged.
#
# A DYNAMIC obstacle has several named poses (a position, or null for "not there"),
# the pose it starts in, and events. An event says "when this TRIGGER happens, go to
# this pose" (or "cycle" for the next pose). Triggers (dynamics.gd):
#   {"type": "time", "seconds": s}     the mission clock reaches s seconds
#   {"type": "waypoint", "cell": c}    the swarm center stands on cell c
#   {"type": "region", "rect": r}      the swarm center is inside the rectangle r
#   {"type": "key"}                    the test key (T) is pressed

const ObstacleScript := preload("res://obstacle.gd")
const Shape := ObstacleScript.Shape

# What each role looks like. A named scenario may only use a shape that fits the role
# of the obstacle; "test" accepts any. Shelves and walls are rectangles, pillars and
# machinery are circles, debris is triangles, rubble is an irregular heap.
const ROLE_SHAPES := {
    "obstacle": [Shape.SQUARE],
    "crate": [Shape.SQUARE],
    "chunk": [Shape.SQUARE],
    "shelf": [Shape.RECTANGLE],
    "wall": [Shape.RECTANGLE],
    "beam": [Shape.RECTANGLE],
    "pallet": [Shape.RECTANGLE],
    "gate": [Shape.RECTANGLE],
    "barrier": [Shape.L_SHAPE],
    "pillar": [Shape.CIRCLE],
    "machine": [Shape.CIRCLE],
    "debris": [Shape.TRIANGLE],
    "rubble": [Shape.IRREGULAR],
    "wreckage": [Shape.QUADRILATERAL]
}

# The order scenarios are listed in (and in the Inspector).
const IDS: Array[String] = ["baseline", "warehouse", "debris", "corridor", "bridge", "dynamic", "surprise", "failure", "shapes", "large", "multi_swarm"]

# The Phase 10 checkboxes, as scenario ids (first one wins in a scene saved with several).
const LEGACY_FLAGS := {
    "demo_bridge": "bridge",
    "demo_corridor": "corridor",
    "demo_shapes": "shapes",
    "demo_large_map": "large",
    "demo_failure": "failure"
}

const CORRIDOR_ROW := 6
const CORRIDOR_WALL_X := 16
const CORRIDOR_WALL_WIDTH := 3
const BRIDGE_X := 16
const BRIDGE_WIDTH := 2

static func is_known(id: String) -> bool:
    return IDS.has(id)

# True if `shape` is allowed for `role` (a role we do not know, or "test", allows any).
static func role_allows(role: String, shape: int) -> bool:
    if role == "test" or not ROLE_SHAPES.has(role):
        return role == "test"
    return ROLE_SHAPES[role].has(shape)

# The scenario `id` as a fresh dictionary. `scene_columns` and `scene_rows` are the
# size of the scene's own grid (the default map is 56 x 30), for the scenarios that
# are built on it. Missing keys get their defaults, so every scenario has every key.
static func definition(id: String, scene_columns: int = 56, scene_rows: int = 30, sealed: bool = false) -> Dictionary:
    var def := {
        "id": id,
        "title": "",
        "kind": "named",
        "description": "",
        # "scene": the grid, start, goal and obstacles of the scene (the default map).
        # "own": this scenario's columns, rows, cell_size, start and goal.
        "grid": "scene",
        "columns": scene_columns, "rows": scene_rows, "cell_size": 48,
        "start": Vector2i(5, 15), "goal": Vector2i(50, 15),
        "scene_obstacles": true,
        "obstacles": [],
        "hazards": [],
        "dynamic": [],
        "failures": [],
        "swarm_setups": [],
        "expected": {}
    }
    match id:
        "baseline":
            def["title"] = ""
            def["description"] = "The default map: five square obstacles in a row and open ground around them."
            def["expected"] = {"outcome": "SUCCESS", "strategy": "FLEXIBLE", "replans": 0}
        "corridor":
            def["title"] = "CORRIDOR"
            def["description"] = "A solid wall with one 1-wide opening on row 6. Only a compact swarm fits through it."
            def["obstacles"] = [
                _o(Shape.RECTANGLE, Vector2i(CORRIDOR_WALL_X, 0), Vector2i(CORRIDOR_WALL_WIDTH, CORRIDOR_ROW), "wall"),
                _o(Shape.RECTANGLE, Vector2i(CORRIDOR_WALL_X, CORRIDOR_ROW + 1), Vector2i(CORRIDOR_WALL_WIDTH, scene_rows - CORRIDOR_ROW - 1), "wall")]
            def["expected"] = {"outcome": "SUCCESS", "strategy": "COMPACT", "replans": 0}
        "bridge":
            def["title"] = "UNSUPPORTED GAP"
            def["description"] = "A strip of unsupported ground (hazard cells) across the whole map. Only a bridge line of Motes can cross it."
            def["hazards"] = [Rect2i(BRIDGE_X, 0, BRIDGE_WIDTH, scene_rows)]
            # A straight line of 7 or 8 Motes cannot end completely on the 6 solid columns beyond the
            # strip, so the planner refuses those sizes before anything moves.
            def["expected"] = {"outcome": "SUCCESS", "strategy": "BRIDGE", "final_formation": "FLEXIBLE", "replans": 0,
                "exceptions": {7: {"outcome": "NO_PATH", "strategy": ""}, 8: {"outcome": "NO_PATH", "strategy": ""}}}
        "surprise":
            def["title"] = "SURPRISE OBSTACLE"
            def["description"] = "The default map, but a crate drops onto the route without any warning when the swarm is six cells away. Nothing announces it: the swarm's sensors have to notice it as they get close. With the sensors off the swarm cannot keep up with its old route and stalls."
            def["obstacles"] = []
            def["dynamic"] = [
                {
                    "id": "crate", "shape": Shape.SQUARE, "size": Vector2i(2, 2), "rotation": 0, "role": "crate",
                    "silent": true,
                    "poses": {"away": null, "ahead": Vector2i(13, 4)},
                    "initial": "away",
                    "events": [{"trigger": {"type": "region", "rect": Rect2i(6, 4, 2, 3)}, "to": "ahead"}]
                }]
            # The crate covers (13..14, 4..5), the row the route runs along. The swarm learns about it
            # only from its sensors (range 4), stops, and replans around it over the open ground.
            def["expected"] = {"outcome": "SUCCESS", "strategy": "FLEXIBLE", "replans": 1, "replacement": "FLEXIBLE", "needs_sensors": true}
        "failure":
            def["title"] = "MOTE FAILURE"
            def["description"] = "The default map. Two seconds into the mission the Mote with id 2 fails and stays where it is, dimmed and crossed out. The swarm recovers with one Mote fewer and carries on around it. (Pressing F during a mission fails the next Mote in every scenario, this one included.)"
            def["failures"] = [
                {"mote": 2, "trigger": {"type": "time", "seconds": 2.0}}]
            # One Mote is lost at 2.0 s, the swarm recovers, plans again from where it stands and
            # succeeds with N - 1 Motes. Losing a Mote is not a replan (that is for obstacles).
            def["expected"] = {"outcome": "SUCCESS", "strategy": "FLEXIBLE", "replans": 0, "failures": 1}
        "shapes":
            def["title"] = "SHAPES TEST"
            def["kind"] = "test"
            def["description"] = "A fixed mixture of single-cell obstacle shapes, to check that a shape never changes what is blocked."
            def["scene_obstacles"] = false
            def["obstacles"] = _shape_test_obstacles()
            def["expected"] = {"outcome": "SUCCESS", "strategy": "FLEXIBLE", "replans": 0}
        "large":
            def["title"] = "LARGE MAP TEST"
            def["kind"] = "test"
            def["description"] = "A 56 x 30 map with nineteen multi-cell obstacles of every footprint type and a snaking route."
            def["grid"] = "own"
            def["columns"] = 56
            def["rows"] = 30
            def["cell_size"] = 30
            def["start"] = Vector2i(2, 10)
            def["goal"] = Vector2i(53, 15)
            def["scene_obstacles"] = false
            def["obstacles"] = _large_test_obstacles()
            def["expected"] = {"outcome": "SUCCESS", "strategy": "FLEXIBLE", "replans": 0}
            if sealed:
                # Three bars close a box around the goal: no route can exist.
                def["title"] = "LARGE MAP TEST (SEALED)"
                def["description"] = "The large map with the goal walled in on purpose. The swarm must report NO PATH."
                def["obstacles"] = def["obstacles"] + [
                    _o(Shape.RECTANGLE, Vector2i(27, 8), Vector2i(5, 1), "test"),
                    _o(Shape.RECTANGLE, Vector2i(27, 12), Vector2i(5, 1), "test"),
                    _o(Shape.RECTANGLE, Vector2i(27, 9), Vector2i(1, 3), "test")]
                def["expected"] = {"outcome": "NO_PATH", "replans": 0}
        "multi_swarm":
            def["title"] = "MULTI-SWARM"
            def["description"] = "Two deterministic swarms cross the default map with separate goals and coordinated reservations."
            def["start"] = Vector2i(3, 3)
            def["goal"] = Vector2i(20, 9)
            def["swarm_setups"] = [
                {"id": "A", "start": Vector2i(3, 3), "goal": Vector2i(20, 9), "size": 3,
                    "color": Color("#59E1FF"), "route_color": Color("#8B7BFF")},
                {"id": "B", "start": Vector2i(20, 3), "goal": Vector2i(3, 9), "size": 3,
                    "color": Color("#FF9EC7"), "route_color": Color("#FFB86B")}
            ]
            def["expected"] = {"outcome": "SUCCESS", "swarms": 2}
        "warehouse":
            def["title"] = "WAREHOUSE"
            def["description"] = "Shelf banks form aisles that force a snaking route past crates, a machine, pillars and structural barriers."
            def["grid"] = "own"
            def["columns"] = 56
            def["rows"] = 30
            def["cell_size"] = 30
            def["start"] = Vector2i(2, 10)
            def["goal"] = Vector2i(53, 15)
            def["scene_obstacles"] = false
            def["obstacles"] = [
                # receiving dock: crates and a structural barrier
                _o(Shape.SQUARE, Vector2i(0, 2), Vector2i(2, 2), "crate"),
                _o(Shape.SQUARE, Vector2i(0, 16), Vector2i(3, 3), "crate"),
                _o(Shape.L_SHAPE, Vector2i(3, 3), Vector2i(3, 3), "barrier", 0),
                # shelf bank 1: closed at the top, the way on is along the bottom
                _o(Shape.RECTANGLE, Vector2i(8, 0), Vector2i(2, 6), "shelf"),
                _o(Shape.RECTANGLE, Vector2i(8, 6), Vector2i(2, 7), "shelf"),
                # the machine in the cross aisle, a crate and a pillar
                _o(Shape.CIRCLE, Vector2i(12, 15), Vector2i(5, 5), "machine"),
                _o(Shape.SQUARE, Vector2i(12, 2), Vector2i(2, 2), "crate"),
                _o(Shape.CIRCLE, Vector2i(18, 0), Vector2i(3, 3), "pillar"),
                # shelf bank 2: closed in the middle, open at the top
                _o(Shape.RECTANGLE, Vector2i(15, 6), Vector2i(2, 6), "shelf"),
                _o(Shape.RECTANGLE, Vector2i(15, 12), Vector2i(2, 2), "shelf"),
                _o(Shape.L_SHAPE, Vector2i(19, 12), Vector2i(3, 3), "barrier", 2),
                # shelf bank 3: closed at the top, the way on is along the bottom
                _o(Shape.RECTANGLE, Vector2i(22, 0), Vector2i(2, 6), "shelf"),
                _o(Shape.RECTANGLE, Vector2i(22, 6), Vector2i(2, 7), "shelf"),
                # packing area at the goal
                _o(Shape.SQUARE, Vector2i(27, 3), Vector2i(2, 2), "crate"),
                _o(Shape.SQUARE, Vector2i(27, 15), Vector2i(3, 3), "crate"),
                _o(Shape.TRIANGLE, Vector2i(29, 0), Vector2i(3, 3), "debris", 2)]
            def["expected"] = {"outcome": "SUCCESS", "strategy": "FLEXIBLE", "replans": 0}
        "debris":
            def["title"] = "DEBRIS FIELD"
            def["description"] = "A collapsed hall: rubble heaps, wreckage, fallen beams and loose debris scattered across open ground."
            def["grid"] = "own"
            def["columns"] = 56
            def["rows"] = 30
            def["cell_size"] = 30
            def["start"] = Vector2i(2, 10)
            def["goal"] = Vector2i(53, 15)
            def["scene_obstacles"] = false
            def["obstacles"] = [
                # collapsed wall corners
                _o(Shape.L_SHAPE, Vector2i(4, 2), Vector2i(3, 3), "barrier", 3),
                _o(Shape.L_SHAPE, Vector2i(3, 14), Vector2i(3, 3), "barrier", 0),
                # rubble heaps
                _o(Shape.IRREGULAR, Vector2i(8, 6), Vector2i(5, 5), "rubble", 0),
                _o(Shape.IRREGULAR, Vector2i(9, 14), Vector2i(5, 5), "rubble", 2),
                _o(Shape.IRREGULAR, Vector2i(23, 8), Vector2i(5, 5), "rubble", 1),
                _o(Shape.IRREGULAR, Vector2i(26, 14), Vector2i(5, 5), "rubble", 3),
                # loose debris
                _o(Shape.TRIANGLE, Vector2i(7, 0), Vector2i(3, 3), "debris", 0),
                _o(Shape.TRIANGLE, Vector2i(15, 2), Vector2i(4, 4), "debris", 1),
                _o(Shape.TRIANGLE, Vector2i(15, 11), Vector2i(3, 3), "debris", 3),
                _o(Shape.TRIANGLE, Vector2i(21, 16), Vector2i(4, 4), "debris", 2),
                # twisted wreckage
                _o(Shape.QUADRILATERAL, Vector2i(17, 7), Vector2i(4, 6), "wreckage"),
                _o(Shape.QUADRILATERAL, Vector2i(24, 1), Vector2i(4, 6), "wreckage"),
                # a fallen beam and a chunk of wall
                _o(Shape.RECTANGLE, Vector2i(12, 0), Vector2i(3, 1), "beam"),
                _o(Shape.SQUARE, Vector2i(20, 3), Vector2i(2, 2), "chunk")]
            def["expected"] = {"outcome": "SUCCESS", "strategy": "FLEXIBLE", "replans": 0}
        "dynamic":
            def["title"] = "DYNAMIC BLOCKAGE"
            def["description"] = "A shelf wall with a wide aisle and a 1-cell service gap. A pallet slides into the aisle when the swarm reaches the marked region, so the swarm must replan through the gap. Key T closes the gap with a gate."
            def["grid"] = "own"
            def["columns"] = 56
            def["rows"] = 30
            def["cell_size"] = 30
            def["start"] = Vector2i(2, 10)
            def["goal"] = Vector2i(53, 15)
            def["scene_obstacles"] = false
            def["obstacles"] = [
                # the shelf wall: aisle on rows 8 to 11, service gap on row 16
                _o(Shape.RECTANGLE, Vector2i(15, 0), Vector2i(2, 8), "shelf"),
                _o(Shape.RECTANGLE, Vector2i(15, 12), Vector2i(2, 4), "shelf"),
                _o(Shape.RECTANGLE, Vector2i(15, 17), Vector2i(2, 3), "shelf"),
                _o(Shape.SQUARE, Vector2i(0, 2), Vector2i(2, 2), "crate"),
                _o(Shape.SQUARE, Vector2i(0, 16), Vector2i(2, 2), "crate"),
                _o(Shape.RECTANGLE, Vector2i(5, 0), Vector2i(4, 1), "shelf"),
                _o(Shape.RECTANGLE, Vector2i(5, 19), Vector2i(4, 1), "shelf"),
                _o(Shape.L_SHAPE, Vector2i(9, 4), Vector2i(3, 3), "barrier", 1),
                _o(Shape.CIRCLE, Vector2i(20, 4), Vector2i(3, 3), "pillar"),
                _o(Shape.CIRCLE, Vector2i(20, 12), Vector2i(3, 3), "pillar"),
                _o(Shape.RECTANGLE, Vector2i(24, 1), Vector2i(2, 5), "shelf"),
                _o(Shape.RECTANGLE, Vector2i(24, 13), Vector2i(2, 5), "shelf"),
                _o(Shape.SQUARE, Vector2i(27, 5), Vector2i(2, 2), "crate"),
                _o(Shape.SQUARE, Vector2i(27, 14), Vector2i(2, 2), "crate"),
                _o(Shape.TRIANGLE, Vector2i(29, 0), Vector2i(3, 3), "debris", 2)]
            def["dynamic"] = [
                {
                    "id": "pallet", "shape": Shape.RECTANGLE, "size": Vector2i(2, 4), "rotation": 0, "role": "pallet",
                    "poses": {"parked": Vector2i(12, 2), "aisle": Vector2i(15, 8)},
                    "initial": "parked",
                    "events": [{"trigger": {"type": "region", "rect": Rect2i(9, 8, 3, 4)}, "to": "aisle"}]
                },
                {
                    "id": "gate", "shape": Shape.RECTANGLE, "size": Vector2i(2, 1), "rotation": 0, "role": "gate",
                    "poses": {"open": null, "closed": Vector2i(15, 16)},
                    "cycle": ["open", "closed"],
                    "initial": "open",
                    "events": [{"trigger": {"type": "key"}, "to": "cycle"}]
                }]
            # The pallet blocks the aisle, so the first route (FLEXIBLE, through the aisle) becomes
            # invalid and the replacement goes through the service gap (COMPACT).
            def["expected"] = {"outcome": "SUCCESS", "strategy": "FLEXIBLE", "replans": 1, "replacement": "COMPACT"}
        _:
            def["id"] = ""
    return def

# What a mission with `swarm_size` Motes should do in this scenario: "expected", with
# the exceptions for that size applied.
static func expected_for(def: Dictionary, swarm_size: int) -> Dictionary:
    var result: Dictionary = def["expected"].duplicate()
    result.erase("exceptions")
    var exceptions: Dictionary = def["expected"].get("exceptions", {})
    if exceptions.has(swarm_size):
        result.merge(exceptions[swarm_size], true)
    return result

# Shorthand for one obstacle entry.
static func _o(shape: int, at: Vector2i, size: Vector2i, role: String, rotation: int = 0) -> Dictionary:
    return {"shape": shape, "at": at, "size": size, "rotation": rotation, "role": role}

# demo_shapes: the default map's five cells with one shape each, plus 14 scattered
# single cells, with room to walk between them. A fixed table.
static func _shape_test_obstacles() -> Array:
    var table := [
        [Vector2i(10, 6), Shape.SQUARE], [Vector2i(11, 6), Shape.RECTANGLE], [Vector2i(12, 6), Shape.TRIANGLE],
        [Vector2i(13, 6), Shape.CIRCLE], [Vector2i(14, 6), Shape.QUADRILATERAL],
        [Vector2i(3, 2), Shape.TRIANGLE], [Vector2i(6, 3), Shape.CIRCLE], [Vector2i(8, 1), Shape.SQUARE],
        [Vector2i(12, 2), Shape.QUADRILATERAL], [Vector2i(15, 3), Shape.RECTANGLE], [Vector2i(18, 2), Shape.TRIANGLE],
        [Vector2i(21, 3), Shape.CIRCLE], [Vector2i(4, 9), Shape.RECTANGLE], [Vector2i(7, 10), Shape.QUADRILATERAL],
        [Vector2i(10, 9), Shape.CIRCLE], [Vector2i(13, 10), Shape.TRIANGLE], [Vector2i(16, 8), Shape.SQUARE],
        [Vector2i(19, 10), Shape.QUADRILATERAL], [Vector2i(22, 9), Shape.RECTANGLE]]
    var list: Array = []
    for entry in table:
        list.append(_o(entry[1], entry[0], Vector2i.ONE, "test"))
    return list

# demo_large_map: nineteen multi-cell obstacles of every footprint type. Two barriers
# force a snaking route: the first leaves a gap at the bottom, the second at the top.
static func _large_test_obstacles() -> Array:
    return [
        _o(Shape.L_SHAPE, Vector2i(2, 3), Vector2i(3, 3), "test", 2),
        _o(Shape.RECTANGLE, Vector2i(2, 15), Vector2i(3, 2), "test", 0),
        _o(Shape.SQUARE, Vector2i(6, 17), Vector2i(2, 2), "test", 0),
        _o(Shape.TRIANGLE, Vector2i(5, 6), Vector2i(3, 3), "test", 1),
        _o(Shape.QUADRILATERAL, Vector2i(10, 0), Vector2i(4, 6), "test", 0),
        _o(Shape.IRREGULAR, Vector2i(10, 6), Vector2i(5, 5), "test", 0),
        _o(Shape.SQUARE, Vector2i(11, 11), Vector2i(2, 2), "test", 0),
        _o(Shape.RECTANGLE, Vector2i(16, 13), Vector2i(2, 3), "test", 0),
        _o(Shape.TRIANGLE, Vector2i(14, 16), Vector2i(4, 4), "test", 0),
        _o(Shape.L_SHAPE, Vector2i(15, 2), Vector2i(3, 3), "test", 3),
        _o(Shape.SQUARE, Vector2i(17, 8), Vector2i(2, 2), "test", 0),
        _o(Shape.SQUARE, Vector2i(21, 7), Vector2i(2, 2), "test", 0),
        _o(Shape.TRIANGLE, Vector2i(20, 9), Vector2i(4, 4), "test", 3),
        _o(Shape.RECTANGLE, Vector2i(21, 13), Vector2i(3, 2), "test", 0),
        _o(Shape.CIRCLE, Vector2i(19, 15), Vector2i(5, 5), "test", 0),
        _o(Shape.RECTANGLE, Vector2i(26, 4), Vector2i(2, 3), "test", 1),
        _o(Shape.SQUARE, Vector2i(27, 14), Vector2i(3, 3), "test", 0),
        _o(Shape.TRIANGLE, Vector2i(26, 0), Vector2i(3, 3), "test", 2),
        _o(Shape.L_SHAPE, Vector2i(25, 17), Vector2i(3, 3), "test", 1)]
