extends Node2D

# The Swarm manager. It is the ONLY component that reads group input and decides
# group movement. Each Mote just draws itself and glides where it is told.
#
# The swarm is a soft, flexible group, not a rigid shape. It has:
#   - a group CENTER (`anchor_cell`) that follows a BFS route or the arrow keys,
#   - one grid cell per Mote (`mote_cells`), all different.
# Motes do not keep fixed offsets from the center. Every step the swarm decides,
# as ONE decision, where each Mote should stand. Every legal arrangement is
# given a score (see _arrangement_cost) that balances staying near the center,
# keeping a comfortable gap between Motes, trailing the heading, keeping clear
# of walls, and not moving more Motes than necessary. Several different shapes
# (V, staggered, loose triangle, column...) can score equally well, so which one
# appears depends on the Motes' current cells, the heading, the obstacles and
# the free cells. The decision is deterministic: same situation, same result.
#
# Execution: every Mote has its own target cell, but the Motes glide with small,
# deterministic start delays (see _start_delays), so they lead and trail one
# another visually. The group decision is only committed once ALL Motes have
# arrived, and the next decision waits for that.
#
# Decision making: a small finite-state controller (SwarmState) decides what the
# swarm is doing and which input is accepted. When Space is pressed the swarm
# PLANS: it first tries the FLEXIBLE formation. If no route exists for it, it
# tries the COMPACT formation, reorganizes into it (RECONFIGURING) and navigates.
# If the world has a hazard strip (an unsupported gap) and neither works, it tries
# a BRIDGE: a straight line of Motes that crosses the gap (see World.bridge_line_valid).
# If nothing works it reports NO_PATH and does not move.

const MOTE_SCENE := preload("res://mote.tscn")
const Pathfinder := preload("res://pathfinder.gd")

# Faint line joining Motes that are close together, so the group reads as one.
const LINK_COLOR := Color(0.35, 0.88, 1.0, 0.35)
const LINK_WIDTH := 6.0

# Planned group route: violet, distinct from cyan, yellow and green.
const ROUTE_COLOR := Color(0.65, 0.55, 0.98, 0.8)

# BRIDGE formation: amber links, and amber highlights for the hazard cells the
# bridge currently stands on and for the line the Motes are forming.
const BRIDGE_COLOR := Color(1.0, 0.72, 0.25)

# Status label colors.
const STATUS_COLOR := Color(0.74, 0.85, 0.95)
const STATUS_GOOD_COLOR := Color(0.29, 0.87, 0.5)
const STATUS_BAD_COLOR := Color(1.0, 0.45, 0.45)

# Two Motes count as linked (and get a faint line) when they are at most this
# many cells apart (rows + columns). The group must always stay linked together,
# directly or through the other Motes, so it can never fall apart.
const LINK_DISTANCE := 2

# ---- Scoring weights (lower total score = better arrangement) ----
# Pull toward the group center, per Mote, times squared distance in cells.
const CENTER_WEIGHT := 1
# Comfortable gap between two Motes, in cells (rows + columns). Gap 1 is a tight
# clump, gap 2 is "one cell of breathing room" (diagonal, or a cell between).
const IDEAL_GAP := 2
# Penalty per pair, times (gap - ideal gap) squared.
const SPACING_WEIGHT := 2
# Penalty per cell a Mote stands AHEAD of the center along the heading, so the
# group trails its leader instead of overtaking it.
const AHEAD_WEIGHT := 2
# Penalty per blocked or edge neighbor of a Mote's cell. Motes spread out in open
# space and only squeeze against walls when there is no room.
const WALL_WEIGHT := 1
# Penalty when no Mote stands on the center cell itself. It keeps one Mote
# "leading" on the center, so the swarm visibly arrives on the goal cell.
const LEADER_WEIGHT := 8
# Cost of moving one Mote WHILE THE CENTER IS TRAVELLING. A Mote only moves when
# that improves the score by more than this, so followers may lag a step and
# the shape changes as the group moves. Settling at rest ignores this cost.
const MOVE_COST := 4

# What one Mote may do in one step: stay, or move one cell in a cardinal
# direction. Fixed order keeps the search deterministic. One-cell steps also mean
# a Mote can never glide across a blocked cell.
const MOTE_STEPS: Array[Vector2i] = [
    Vector2i.ZERO,
    Vector2i.UP,
    Vector2i.DOWN,
    Vector2i.LEFT,
    Vector2i.RIGHT
]

# If the swarm tries this many times in a row to close up so it can advance and
# still cannot, it gives up (STALLED) instead of shuffling forever.
const MAX_REGROUP_STEPS := 12

# ---- Formation modes ----
# FLEXIBLE: the default loose swarm. It spreads out (gap 2), may stand up to
#   `cohesion_radius` steps from the center, and when PLANNING it needs at least
#   FLEXIBLE_MIN_OPEN free cells in the 3 x 3 block around the center, so it
#   will not be routed through a 1-wide corridor.
# COMPACT: a tight cluster (gap 1). Planning only needs three free cells within
#   COMPACT_RADIUS of the center, so it fits narrow passages, and "is compact"
#   means every Mote is within COMPACT_RADIUS. While travelling, a Mote may trail
#   up to COMPACT_TRAVEL_RADIUS steps behind the center, so a line of Motes can
#   follow its leader around a corner one step at a time.
# BRIDGE: a straight, contiguous line of Motes along the crossing direction. It
#   may stand over hazard cells as long as at least one Mote is on solid ground
#   (World.bridge_line_valid), so it can cross a gap of W cells with W + 1 Motes.
#   The whole line moves one cell at a time. It is only used when the world has
#   a hazard strip and neither FLEXIBLE nor COMPACT can reach the goal.
enum FormationMode { FLEXIBLE, COMPACT, BRIDGE }

const COMPACT_RADIUS := 1
const COMPACT_TRAVEL_RADIUS := 2
const COMPACT_GAP := 1

# COMPACT mode only: penalty for each Mote outside the COMPACT_RADIUS zone around
# the center. It is larger than the movement and wall terms, so compactness wins
# whenever it is possible and cannot be lost to a tie-break.
const COMPACT_PULL := 10
const FLEXIBLE_MIN_OPEN := 6

# ---- Finite-state controller ----
#   IDLE           at rest, waiting; arrow keys and Space accepted
#   MANUAL         driven by the arrow keys; arrow keys and Space accepted
#   PLANNING       choosing a strategy; all input ignored
#   RECONFIGURING  moving into the COMPACT formation; all input ignored
#   NAVIGATING     following a route; all input ignored
#   SUCCESS        reached the goal; arrow keys and Space accepted
#   NO_PATH        no strategy found a route; the arrangement is preserved
#   STALLED        could not continue; the arrangement is preserved
# R cancels every state and restores the starting swarm.
enum SwarmState {
    IDLE,
    MANUAL,
    PLANNING,
    RECONFIGURING,
    NAVIGATING,
    SUCCESS,
    NO_PATH,
    STALLED
}

# How long PLANNING lasts, in seconds, so the status can be read. The planner
# itself is instant.
const PLANNING_PAUSE := 0.4

# If reconfiguring has not finished after this many steps it gives up.
const MAX_RECONFIG_STEPS := 12

# BRIDGE: how far from the group center a start line is searched, how many extra
# cells (beyond cohesion_radius) the Motes may use while gathering into the line,
# and how many Motes are tried when explaining "not enough Motes".
const BRIDGE_START_SEARCH_RADIUS := 2
const BRIDGE_GATHER_EXTRA := 2
const BRIDGE_MAX_MOTES_CHECK := 8

# How far (in steps through free cells) a FLEXIBLE Mote may be from the group
# center. Larger = looser, more varied arrangements. Smaller = tighter cluster.
@export var cohesion_radius := 3

# Motes start their glide one after another, front-most first, this many seconds
# apart. The leader goes first and the others ripple behind, so the group
# stretches and compresses as it moves. 0 = everyone starts together.
@export var stagger_delay := 0.05

# Gliding is sped up by this factor to offset the waiting added by the stagger.
# Measured: one cell step while holding a key takes about 15 physics frames,
# versus 12 with a synchronized glide. Raise this (or lower stagger_delay) to go
# faster; lower it for a slower, softer glide.
@export var glide_speed_scale := 1.6

# Where the Motes stand at the start and after R, as offsets from World.start_cell.
# Used ONLY for that starting arrangement. They are not a formation: once the
# swarm moves, the Motes are free to take other cells. The number of offsets is
# the number of Motes.
@export var spawn_offsets: Array[Vector2i] = [
    Vector2i(-1, 0),
    Vector2i(0, 0),
    Vector2i(1, 0)
]

var motes: Array[Node2D] = []

# Logical grid cell of each Mote (same order as `motes`). This is the truth the
# swarm reasons about; the Mote's pixel position only follows it.
var mote_cells: Array[Vector2i] = []

# Group center. During a glide, `pending_*` hold where everyone is heading;
# they become the real values once ALL Motes have arrived.
var anchor_cell := Vector2i.ZERO
var pending_anchor := Vector2i.ZERO
var pending_cells: Array[Vector2i] = []

# Direction the group last moved (or tried to move). The preferred cells trail
# behind it, so the swarm looks like it is following a leader.
var heading := Vector2i.RIGHT

# True while the Motes are gliding to their next cells.
var moving := false

# True once the Motes have closed up around the anchor and nothing more would
# improve. Avoids re-checking every frame while the swarm is at rest.
var settled := true

var regroup_steps := 0

var state: SwarmState = SwarmState.IDLE
var formation_mode: FormationMode = FormationMode.FLEXIBLE

# Why the swarm is in its current state (shown next to the status, printed on
# failures). Also the planner's results, kept for future metrics.
var status_note := ""
var strategy_name := ""
var flexible_explored := 0
var compact_explored := 0
var bridge_explored := 0

# BRIDGE: the direction the line points (the crossing direction), the front cell
# the line forms at, and the cells of that starting line.
var bridge_direction := Vector2i.RIGHT
var bridge_front := Vector2i.ZERO
var bridge_targets: Array[Vector2i] = []

var planning_time_left := 0.0
var reconfig_steps := 0

# The group route, as CENTER cells. `route` holds the centers still to visit
# AFTER `route_start`; `route_index` is the next one. route_start is kept so the
# whole route can be drawn.
var route: Array[Vector2i] = []
var route_index := 0
var route_start := Vector2i.ZERO

# Space was pressed; planning starts at the next cell boundary so the group
# never plans from a half-way position.
var navigate_requested := false

var pathfinder
var status_label: Label

@onready var world: Node2D = $"../World"

func _ready() -> void:
    pathfinder = Pathfinder.new(world)

    if spawn_offsets.size() > 4:
        push_warning("Swarm: the arrangement search tries every combination and is meant for 4 Motes or fewer.")

    for offset in spawn_offsets:
        var mote: Node2D = MOTE_SCENE.instantiate()
        mote.setup(world)
        mote.speed *= glide_speed_scale
        add_child(mote)
        motes.append(mote)
        mote_cells.append(Vector2i.ZERO)

    # Small status text in the free strip below the grid.
    status_label = Label.new()
    status_label.position = Vector2(8, 624)
    status_label.add_theme_font_size_override("font_size", 14)
    add_child(status_label)

    if not _spawn_is_valid():
        push_warning("Swarm: spawn_offsets do not give every Mote its own free cell near start_cell %s." % world.start_cell)

    # A changed layout makes any plan and any Mote position suspect: start over.
    world.layout_changed.connect(reset_formation)

    reset_formation()

# The starting arrangement must be all-different free cells inside the start
# center's cohesion region.
func _spawn_is_valid() -> bool:
    var region: Array[Vector2i] = world.cells_near(world.start_cell, cohesion_radius)
    var seen := {}
    for cell in _spawn_cells():
        if not region.has(cell) or seen.has(cell):
            return false
        seen[cell] = true
    return true

func _spawn_cells() -> Array[Vector2i]:
    var cells: Array[Vector2i] = []
    for offset in spawn_offsets:
        cells.append(world.start_cell + offset)
    return cells

# ---------- Per-frame control ----------

func _physics_process(delta: float) -> void:
    if Input.is_action_just_pressed("reset"):
        reset_formation()
        return

    # Space only counts in states that accept input (not while planning,
    # reconfiguring or navigating).
    if Input.is_action_just_pressed("navigate") and _accepts_input():
        navigate_requested = true

    if moving:
        _advance_move(delta)
    elif state == SwarmState.PLANNING:
        _tick_planning(delta)
    else:
        _choose_next_move()

    # Redraw the link lines while the Motes are gliding.
    if moving:
        queue_redraw()

# Arrow keys and Space are only accepted in these states.
func _accepts_input() -> bool:
    return state == SwarmState.IDLE or state == SwarmState.MANUAL \
        or state == SwarmState.SUCCESS or state == SwarmState.NO_PATH \
        or state == SwarmState.STALLED

# Puts the swarm back at its starting arrangement, FLEXIBLE and IDLE, with no
# move pending. It cancels every state: planning, reconfiguring and navigating.
# Works even if a move is in progress.
func reset_formation() -> void:
    moving = false
    anchor_cell = world.start_cell
    pending_anchor = anchor_cell
    heading = Vector2i.RIGHT
    mote_cells = _spawn_cells()
    pending_cells = mote_cells.duplicate()
    for i in motes.size():
        motes[i].place_at(world.cell_to_world(mote_cells[i]))
    # The start arrangement is the intended look, so don't reshuffle it until
    # the swarm actually moves.
    settled = true
    regroup_steps = 0
    reconfig_steps = 0
    planning_time_left = 0.0
    navigate_requested = false
    formation_mode = FormationMode.FLEXIBLE
    strategy_name = ""
    bridge_targets.clear()
    _clear_route()
    _set_state(SwarmState.IDLE)
    queue_redraw()

# Advances every gliding Mote toward its target. The group finishes together:
# the anchor and cells are only committed once ALL Motes have arrived.
func _advance_move(delta: float) -> void:
    var all_arrived := true
    for mote in motes:
        if not mote.step_move(delta):
            all_arrived = false

    if not all_arrived:
        return

    anchor_cell = pending_anchor
    mote_cells = pending_cells.duplicate()
    moving = false
    settled = false

    # Decide the next step right now. If a key is held or the route continues,
    # Motes that keep moving glide on with no pause or color flicker; otherwise
    # everyone goes IDLE together.
    if not _choose_next_move():
        for mote in motes:
            mote.finish_move()
    queue_redraw()

# Called whenever every Mote is exactly on a cell center. Decides the group's
# next step and returns true if any Mote started to glide.
func _choose_next_move() -> bool:
    # A Space press starts planning, but only from a state that accepts input.
    if navigate_requested:
        navigate_requested = false
        if _accepts_input():
            _start_planning()
            return false

    if state == SwarmState.PLANNING:
        return false
    if state == SwarmState.RECONFIGURING:
        return _reconfigure_step()

    # 1. Where would the group like its center to go next?
    var wants_advance := false
    var desired := anchor_cell
    var step_heading := heading

    if state == SwarmState.NAVIGATING:
        if route_index < route.size():
            desired = route[route_index]
            step_heading = desired - anchor_cell
            wants_advance = true
    elif _accepts_input():
        var direction := _read_direction()
        if direction != Vector2i.ZERO:
            desired = anchor_cell + direction
            step_heading = direction
            wants_advance = true

    # 2. Try to advance the center. This only succeeds if EVERY Mote gets a
    #    valid, unique cell near the new center. Otherwise nobody moves for it.
    if wants_advance:
        # In BRIDGE mode the whole line shifts one cell; otherwise search.
        var arrangement: Array[Vector2i] = []
        if formation_mode == FormationMode.BRIDGE:
            arrangement = _bridge_shift(step_heading)
        else:
            arrangement = _best_arrangement(desired, step_heading, MOVE_COST, true)
        if not arrangement.is_empty():
            regroup_steps = 0
            if state == SwarmState.NAVIGATING:
                route_index += 1
            else:
                _enter_manual()
            return _begin_step(desired, step_heading, arrangement)

        # Could not advance (blocked, out of bounds, too cramped, or Motes too
        # spread out). Face that way, then close up around the current center.
        if step_heading != heading:
            heading = step_heading
            settled = false

    # 3. Settle: move Motes toward their preferred cells around the current
    #    center. This is also how a lagging swarm catches up before advancing.
    if not settled and formation_mode != FormationMode.BRIDGE:
        # A bridge line never tidies itself: it only ever moves as a whole.
        # Settling is free of movement cost. It only moves a Mote when that
        # strictly improves the score, so it ends as soon as nothing improves.
        var arrangement := _best_arrangement(anchor_cell, heading, 0)
        if not arrangement.is_empty() and arrangement != mote_cells:
            if wants_advance:
                regroup_steps += 1
                if regroup_steps > MAX_REGROUP_STEPS:
                    _fail(SwarmState.STALLED, "the Motes could not keep up with the route")
                    return false
            return _begin_step(anchor_cell, heading, arrangement)
        settled = true

    # 4. Nothing to do. Say how a route or a manual drive ended.
    if state == SwarmState.NAVIGATING:
        if wants_advance:
            _fail(SwarmState.STALLED, "the Motes could not keep up with the route")
        else:
            _set_state(SwarmState.SUCCESS)
            print("Swarm: GOAL REACHED, center at %s, Motes at %s." % [anchor_cell, mote_cells])
    elif state == SwarmState.MANUAL:
        _set_state(SwarmState.IDLE)
    return false

# A manual step is starting: an old route or result no longer applies.
func _enter_manual() -> void:
    if state == SwarmState.SUCCESS or state == SwarmState.NO_PATH or state == SwarmState.STALLED:
        _clear_route()
        queue_redraw()
    _set_state(SwarmState.MANUAL)

# Starts everyone gliding to `new_cells` (centered on `new_anchor`) at the same
# time. Motes whose cell does not change simply stay put. If nobody needs to
# move, the new state is committed immediately.
func _begin_step(new_anchor: Vector2i, new_heading: Vector2i, new_cells: Array[Vector2i]) -> bool:
    pending_anchor = new_anchor
    pending_cells = new_cells.duplicate()
    heading = new_heading

    var delays := _start_delays(new_cells, new_heading)
    var any_moves := false
    for i in motes.size():
        if new_cells[i] != mote_cells[i]:
            motes[i].begin_move_to(world.cell_to_world(new_cells[i]), delays[i])
            any_moves = true
        else:
            motes[i].finish_move()

    if any_moves:
        moving = true
        return true

    anchor_cell = new_anchor
    settled = false
    return false

# ---------- State and status ----------

func _set_state(new_state: SwarmState) -> void:
    state = new_state
    if new_state != SwarmState.NO_PATH and new_state != SwarmState.STALLED:
        status_note = ""
    _update_status()

func _status_text() -> String:
    var mode_name := "FLEXIBLE"
    if formation_mode == FormationMode.COMPACT:
        mode_name = "COMPACT"
    elif formation_mode == FormationMode.BRIDGE:
        mode_name = "BRIDGE"
    var text := ""
    match state:
        SwarmState.IDLE:
            text = "IDLE"
        SwarmState.MANUAL:
            text = "MANUAL CONTROL"
        SwarmState.PLANNING:
            text = "PLANNING"
        SwarmState.RECONFIGURING:
            text = "RECONFIGURING -> " + mode_name
        SwarmState.NAVIGATING:
            text = "NAVIGATING (%s)" % mode_name
        SwarmState.SUCCESS:
            text = "GOAL REACHED"
        SwarmState.NO_PATH:
            text = "NO PATH"
        SwarmState.STALLED:
            text = "STALLED"
    if status_note != "":
        text += ": " + status_note
    return text

func _update_status() -> void:
    if status_label == null:
        return
    status_label.text = _status_text()
    var color := STATUS_COLOR
    if state == SwarmState.SUCCESS:
        color = STATUS_GOOD_COLOR
    elif state == SwarmState.NO_PATH or state == SwarmState.STALLED:
        color = STATUS_BAD_COLOR
    status_label.add_theme_color_override("font_color", color)

# Enters NO_PATH or STALLED. Nothing moves: `settled` is set so the swarm does
# not tidy its arrangement either, and the current safe arrangement is kept.
func _fail(failure_state: SwarmState, reason: String) -> void:
    status_note = reason
    _set_state(failure_state)
    settled = true
    print("Swarm: %s - %s." % ["NO PATH" if failure_state == SwarmState.NO_PATH else "STALLED", reason])
    queue_redraw()

# ---------- Strategy planner ----------

func _start_planning() -> void:
    flexible_explored = 0
    compact_explored = 0
    bridge_explored = 0
    _clear_route()
    planning_time_left = PLANNING_PAUSE
    _set_state(SwarmState.PLANNING)
    queue_redraw()

func _tick_planning(delta: float) -> void:
    planning_time_left -= delta
    if planning_time_left <= 0.0:
        _run_planner()

# Picks a strategy using only measurable rules:
#   1. FLEXIBLE: a group route where the center has room to spread out.
#   2. COMPACT: if no flexible route exists, a route for a tight cluster. The
#      swarm first has to fit that cluster around its current center.
#   3. If the world has a hazard strip: BRIDGE, a line of Motes that crosses it.
#   4. Nothing works: NO_PATH, with the reasons.
func _run_planner() -> void:
    var count := motes.size()

    # Strategy 1: FLEXIBLE
    var flexible_route: Array[Vector2i] = pathfinder.find_group_path(
        anchor_cell, world.goal_cell, count, cohesion_radius, FLEXIBLE_MIN_OPEN)
    flexible_explored = pathfinder.explored_count
    if pathfinder.path_found:
        formation_mode = FormationMode.FLEXIBLE
        strategy_name = "FLEXIBLE"
        print("Swarm planner: FLEXIBLE route found, %d steps, %d cells explored." % [
            flexible_route.size(), flexible_explored])
        _begin_route(flexible_route)
        return

    print("Swarm planner: no FLEXIBLE route (%d cells explored). Trying COMPACT." % flexible_explored)

    # Strategy 2: COMPACT. Can the Motes even gather around the current center?
    if not world.cluster_fits(anchor_cell, count, COMPACT_RADIUS):
        var no_fit := "no flexible route, and a compact group does not fit around %s" % anchor_cell
        if world.has_hazards():
            _try_bridge(no_fit)
        else:
            _fail(SwarmState.NO_PATH, no_fit)
        return

    var compact_route: Array[Vector2i] = pathfinder.find_group_path(
        anchor_cell, world.goal_cell, count, COMPACT_RADIUS)
    compact_explored = pathfinder.explored_count
    if not pathfinder.path_found:
        var no_route := "no flexible route (%d explored) and no compact route (%d explored)" % [
            flexible_explored, compact_explored]
        # Strategy 3: BRIDGE, only when a bridge scenario is active.
        if world.has_hazards():
            print("Swarm planner: no COMPACT route (%d cells explored). A hazard strip is present, trying BRIDGE." % compact_explored)
            _try_bridge(no_route)
        else:
            _fail(SwarmState.NO_PATH, no_route)
        return

    formation_mode = FormationMode.COMPACT
    strategy_name = "COMPACT"
    print("Swarm planner: COMPACT route found, %d steps, %d cells explored." % [
        compact_route.size(), compact_explored])
    _begin_route(compact_route)

    # Gather into the compact cluster first, unless the Motes are already in it.
    if state == SwarmState.NAVIGATING and not _is_compact(mote_cells, anchor_cell):
        reconfig_steps = 0
        _set_state(SwarmState.RECONFIGURING)
        print("Swarm planner: reconfiguring into a compact formation.")

# Stores the chosen route and starts following it (or finishes at once if the
# center is already on the goal).
func _begin_route(chosen: Array[Vector2i]) -> void:
    route = chosen
    route_index = 0
    route_start = anchor_cell
    regroup_steps = 0
    settled = false

    if route.is_empty():
        _set_state(SwarmState.SUCCESS)
        print("Swarm: GOAL REACHED, the center is already on the goal %s." % world.goal_cell)
    else:
        # Face the first step so the Motes trail behind the direction of travel.
        heading = route[0] - anchor_cell
        _set_state(SwarmState.NAVIGATING)
    queue_redraw()

func _clear_route() -> void:
    route.clear()
    route_index = 0

# ---------- Reconfiguring ----------

# One step of gathering into the COMPACT formation or the BRIDGE line, using
# ordinary one-cell Mote steps (staggered glides, unique cells, never blocked,
# hazard or out of bounds). Moving is free here, so lagging Motes always close
# up; it ends when no step improves the arrangement. Then the swarm checks that
# the formation really exists.
func _reconfigure_step() -> bool:
    var is_bridge := formation_mode == FormationMode.BRIDGE
    var formation_name := "bridge" if is_bridge else "compact"

    var arrangement := _best_arrangement(anchor_cell, heading, 0)
    if not arrangement.is_empty() and arrangement != mote_cells:
        reconfig_steps += 1
        if reconfig_steps > MAX_RECONFIG_STEPS:
            _fail(SwarmState.STALLED, "reconfiguration into a %s formation did not finish" % formation_name)
            return false
        return _begin_step(anchor_cell, heading, arrangement)

    var ready := _is_bridge_formed() if is_bridge else _is_compact(mote_cells, anchor_cell)
    if ready:
        if is_bridge:
            anchor_cell = bridge_front    # the line's front cell is now the center
        _set_state(SwarmState.NAVIGATING)
        print("Swarm planner: %s formation ready. Navigating." % formation_name)
        return _choose_next_move()

    _fail(SwarmState.STALLED, "the Motes could not gather into a %s formation" % formation_name)
    return false

# True if every Mote is within COMPACT_RADIUS steps of the center (and so the
# group is one tight cluster).
func _is_compact(cells: Array[Vector2i], center: Vector2i) -> bool:
    var near: Array[Vector2i] = world.cells_near(center, COMPACT_RADIUS)
    for cell in cells:
        if not near.has(cell):
            return false
    return _is_linked(cells)

# ---------- Strategy 3: BRIDGE ----------

# Tries to cross a hazard strip with a straight line of Motes. Only called when
# the world has hazards and FLEXIBLE and COMPACT both failed (`earlier_reasons`
# says why). Either starts the bridge (RECONFIGURING or NAVIGATING) or fails with
# a clear reason: no room for the line, not enough Motes, or no bridge route.
func _try_bridge(earlier_reasons: String) -> void:
    var count := motes.size()
    var direction := _bridge_direction()

    var fronts := _bridge_start_fronts(direction, count)
    if fronts.is_empty():
        _fail(SwarmState.NO_PATH, "%s, and there is no room for a bridge line near %s" % [earlier_reasons, anchor_cell])
        return

    # The start line needing the least movement that has a route wins.
    for front in fronts:
        var bridge_route: Array[Vector2i] = pathfinder.find_bridge_path(front, world.goal_cell, direction, count)
        bridge_explored = pathfinder.explored_count
        if pathfinder.path_found:
            _start_bridging(front, direction, bridge_route)
            return

    var needed := _min_motes_for_bridge(direction)
    if needed > 0:
        _fail(SwarmState.NO_PATH, "%s, and a bridge needs at least %d Motes (have %d)" % [earlier_reasons, needed, count])
    else:
        _fail(SwarmState.NO_PATH, "%s, and no bridge route exists" % earlier_reasons)

# The line points along the dominant axis from the center toward the goal.
func _bridge_direction() -> Vector2i:
    var delta: Vector2i = world.goal_cell - anchor_cell
    if abs(delta.x) >= abs(delta.y):
        return Vector2i.RIGHT if delta.x >= 0 else Vector2i.LEFT
    return Vector2i.DOWN if delta.y >= 0 else Vector2i.UP

# Start lines the swarm could form, best first: lines whose cells are all on
# solid ground within BRIDGE_START_SEARCH_RADIUS of the center (cheapest total
# Mote movement first, ties in a fixed order), plus the line the Motes already
# stand in, for example after stopping on a bridge.
func _bridge_start_fronts(direction: Vector2i, count: int) -> Array[Vector2i]:
    var scored: Array = []
    var candidates: Array[Vector2i] = world.cells_near(anchor_cell, BRIDGE_START_SEARCH_RADIUS)

    var existing := _existing_line_front(direction)
    if not existing.is_empty() and not candidates.has(existing[0]):
        candidates.append(existing[0])

    for order in candidates.size():
        var front := candidates[order]
        if not world.bridge_line_valid(front, direction, count):
            continue
        var cells: Array[Vector2i] = world.bridge_line_cells(front, direction, count)
        var all_ground := true
        for cell in cells:
            if not world.is_free(cell):
                all_ground = false
        var already_formed := _same_cells(cells, mote_cells)
        if not all_ground and not already_formed:
            continue    # the Motes cannot walk onto hazard cells to form it
        scored.append([_min_assignment_cost(mote_cells, cells, 0, 0), order, front])

    scored.sort_custom(func(a: Array, b: Array) -> bool:
        return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))

    var fronts: Array[Vector2i] = []
    for entry in scored:
        fronts.append(entry[2])
    return fronts

# If the Motes already stand in one straight, contiguous line along `direction`,
# returns [its front cell], otherwise [].
func _existing_line_front(direction: Vector2i) -> Array[Vector2i]:
    var result: Array[Vector2i] = []
    var ordered: Array[Vector2i] = mote_cells.duplicate()
    ordered.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
        return a.x * direction.x + a.y * direction.y < b.x * direction.x + b.y * direction.y)
    for i in range(1, ordered.size()):
        if ordered[i] - ordered[i - 1] != direction:
            return result
    result.append(ordered[-1])
    return result

func _same_cells(a: Array, b: Array) -> bool:
    if a.size() != b.size():
        return false
    for cell in a:
        if not b.has(cell):
            return false
    return true

# For the failure message: the smallest swarm (up to BRIDGE_MAX_MOTES_CHECK) that
# would have a bridge route, or -1 if even that is not enough.
func _min_motes_for_bridge(direction: Vector2i) -> int:
    for n in range(motes.size() + 1, BRIDGE_MAX_MOTES_CHECK + 1):
        for front in world.cells_near(anchor_cell, BRIDGE_START_SEARCH_RADIUS):
            var all_ground := true
            var line: Array[Vector2i] = world.bridge_line_cells(front, direction, n)
            for cell in line:
                if not world.is_free(cell):
                    all_ground = false
            if not all_ground:
                continue
            pathfinder.find_bridge_path(front, world.goal_cell, direction, n)
            if pathfinder.path_found:
                return n
    return -1

# Commits to the bridge strategy. If the Motes are not yet standing in the line,
# they gather into it first (RECONFIGURING).
func _start_bridging(front: Vector2i, direction: Vector2i, bridge_route: Array[Vector2i]) -> void:
    formation_mode = FormationMode.BRIDGE
    strategy_name = "BRIDGE"
    bridge_direction = direction
    bridge_front = front
    var line_cells: Array[Vector2i] = world.bridge_line_cells(front, direction, motes.size())
    bridge_targets = line_cells
    route = bridge_route
    route_index = 0
    route_start = front
    regroup_steps = 0
    reconfig_steps = 0
    heading = direction
    settled = true     # a bridge line never tidies itself
    print("Swarm planner: BRIDGE route found, %d steps, %d cells explored (line along %s from %s)." % [
        bridge_route.size(), bridge_explored, direction, front])

    if _is_bridge_formed():
        anchor_cell = front
        _set_state(SwarmState.NAVIGATING)
    else:
        _set_state(SwarmState.RECONFIGURING)
        print("Swarm planner: forming the bridge line %s." % [bridge_targets])
    queue_redraw()

func _is_bridge_formed() -> bool:
    return _same_cells(bridge_targets, mote_cells)

# One whole-line step in `step`: every Mote moves one cell the same way. Legal
# only if the Motes stand exactly in the line behind the current front and the
# shifted line is still valid (World.bridge_line_valid). Returns the new cells,
# or an empty array if the step is not allowed.
func _bridge_shift(step: Vector2i) -> Array[Vector2i]:
    var result: Array[Vector2i] = []
    var count := motes.size()
    var current_line: Array[Vector2i] = world.bridge_line_cells(anchor_cell, bridge_direction, count)
    if not _same_cells(current_line, mote_cells):
        return result
    if not world.bridge_line_valid(anchor_cell + step, bridge_direction, count):
        return result
    for cell in mote_cells:
        result.append(cell + step)
    return result

# ---------- Formation mode rules ----------

# The cohesion radius that is a HARD rule right now. COMPACT travel keeps every
# Mote within COMPACT_TRAVEL_RADIUS steps of the center (tighter than FLEXIBLE).
# While RECONFIGURING the wider flexible radius applies, so Motes that are
# farther away can step inward.
func _hard_radius() -> int:
    if formation_mode == FormationMode.BRIDGE:
        # Only used while gathering into the line, from wherever the Motes are.
        return cohesion_radius + BRIDGE_GATHER_EXTRA
    if formation_mode == FormationMode.COMPACT and state != SwarmState.RECONFIGURING:
        return COMPACT_TRAVEL_RADIUS
    return cohesion_radius

func _ideal_gap() -> int:
    if formation_mode == FormationMode.FLEXIBLE:
        return IDEAL_GAP
    return COMPACT_GAP

# ---------- Timing of the glide ----------

# How long each Mote waits before it starts gliding (same order as `motes`).
# Moving Motes are ranked by how far forward their TARGET cell is along the
# heading, front-most first, and the Mote of rank r waits r * stagger_delay.
# Ties are broken by Mote order, so the result is always the same.
#
# Safety rule: if Mote A is heading into the cell Mote B is leaving, A must not
# start before B. All Motes glide at the same speed, so A then never catches up
# with B and the two can never overlap. Motes whose cells and targets do not
# touch stay at least one cell (48 px) apart no matter how they are timed.
func _start_delays(new_cells: Array[Vector2i], new_heading: Vector2i) -> Array[float]:
    var delays: Array[float] = []
    var movers: Array[int] = []
    for i in motes.size():
        delays.append(0.0)
        if new_cells[i] != mote_cells[i]:
            movers.append(i)

    movers.sort_custom(func(a: int, b: int) -> bool:
        var forward_a := new_cells[a].x * new_heading.x + new_cells[a].y * new_heading.y
        var forward_b := new_cells[b].x * new_heading.x + new_cells[b].y * new_heading.y
        if forward_a != forward_b:
            return forward_a > forward_b
        return a < b)

    for rank in movers.size():
        delays[movers[rank]] = rank * stagger_delay

    # Enter-after-leave rule, repeated until nothing changes (chains of Motes).
    var changed := true
    var passes := 0
    while changed and passes <= movers.size():
        changed = false
        passes += 1
        for a in movers:
            for b in movers:
                if a != b and new_cells[a] == mote_cells[b] and delays[a] < delays[b]:
                    delays[a] = delays[b]
                    changed = true

    return delays

# ---------- Choosing cells for the Motes ----------

# The best arrangement of the Motes for a group centered on `center`, or an
# empty array if there is none. The result lists one cell per Mote (same order
# as `motes`), each at most one step from where that Mote is now.
#
# Every combination of "stay or step one cell" for all Motes is checked. An
# arrangement is LEGAL if: each cell is inside the center's cohesion region
# (free cells within cohesion_radius steps), no two Motes share a cell, no two
# Motes swap places (they would glide through each other), and the Motes stay
# linked as one group. The legal arrangement with the lowest score wins.
#
# `move_cost` is what each moving Mote adds to the score. While the center is
# travelling it is MOVE_COST, so a follower may lag a step instead of moving
# every single time (this is what makes the shape change while moving). When the
# swarm settles (stopped, or catching up) the caller passes 0: moving is free,
# so lagging Motes always close up. A tie never causes a move.
#
# `must_move` is true when the center is advancing: at least one Mote has to
# glide, so the center never runs ahead of the visible swarm. The cheapest
# mover is chosen, which is usually the leader stepping forward while the
# followers lag a step.
#
# The formation mode changes two things: the cohesion radius that is a hard rule
# (see _hard_radius) and the comfortable gap between Motes (see _ideal_gap).
func _best_arrangement(center: Vector2i, step_heading: Vector2i, move_cost: int = MOVE_COST, must_move: bool = false) -> Array[Vector2i]:
    var result: Array[Vector2i] = []
    var radius := _hard_radius()
    if not world.cluster_fits(center, motes.size(), radius):
        return result

    # The cells the swarm may use, each with its number of wall contacts.
    var region := {}
    for cell in world.cells_near(center, radius):
        region[cell] = _wall_contacts(cell)

    # What each Mote may do: stay or step, as long as it ends up in the region.
    var options: Array = []
    for i in motes.size():
        var cell_options: Array[Vector2i] = []
        for step in MOTE_STEPS:
            var cell := mote_cells[i] + step
            if region.has(cell):
                cell_options.append(cell)
        if cell_options.is_empty():
            return result    # this Mote cannot get anywhere near the center
        options.append(cell_options)

    # COMPACT mode: the cells that count as "compact" (within COMPACT_RADIUS).
    var compact_zone := {}
    if formation_mode == FormationMode.COMPACT:
        for cell in world.cells_near(center, COMPACT_RADIUS):
            compact_zone[cell] = true

    var context := {"center": center, "heading": step_heading, "region": region,
        "move_cost": move_cost, "must_move": must_move, "ideal_gap": _ideal_gap(),
        "compact_zone": compact_zone}
    # BRIDGE: while gathering, the only goal is to stand on the line's cells.
    if formation_mode == FormationMode.BRIDGE:
        context["bridge_targets"] = bridge_targets
    var best := {"score": 1 << 30, "movers": 1 << 30, "cells": result}
    var chosen: Array[Vector2i] = []
    _search_arrangements(0, options, chosen, context, best)

    result.assign(best["cells"])
    return result

# Tries every combination (depth-first), skipping repeated cells.
func _search_arrangements(i: int, options: Array, chosen: Array[Vector2i], context: Dictionary, best: Dictionary) -> void:
    if i == options.size():
        _consider_arrangement(chosen, context, best)
        return

    for cell in options[i]:
        if chosen.has(cell):
            continue
        chosen.append(cell)
        _search_arrangements(i + 1, options, chosen, context, best)
        chosen.pop_back()

func _consider_arrangement(cells: Array[Vector2i], context: Dictionary, best: Dictionary) -> void:
    # Two Motes exchanging cells would glide through each other.
    for i in cells.size():
        for j in range(i + 1, cells.size()):
            if cells[i] == mote_cells[j] and cells[j] == mote_cells[i] and cells[i] != mote_cells[i]:
                return

    if not _is_linked(cells):
        return

    var movers := 0
    for i in cells.size():
        if cells[i] != mote_cells[i]:
            movers += 1

    if movers == 0 and context["must_move"]:
        return

    var score := _arrangement_cost(cells, context) + int(context["move_cost"]) * movers

    # Strictly better score wins; at an equal score fewer movers wins; otherwise
    # the combination found first is kept (the search order is fixed).
    if score < best["score"] or (score == best["score"] and movers < best["movers"]):
        best["score"] = score
        best["movers"] = movers
        best["cells"] = cells.duplicate()

# How good an arrangement is, ignoring how far the Motes have to move to get
# there. Lower is better. Terms (weights are the constants at the top):
#   - center: each Mote's squared distance from the group center,
#   - spacing: each pair's gap should be about the mode's ideal gap
#     (IDEAL_GAP when flexible, COMPACT_GAP when compact),
#   - heading: Motes should not stand ahead of the center,
#   - walls: Motes prefer cells that do not touch walls or the grid edge,
#   - leader: one Mote should stand on the center cell,
#   - compact pull (COMPACT mode only): Motes should be within COMPACT_RADIUS.
# A V, a staggered group and a loose triangle can all score the same, which is
# what lets the swarm take different shapes in different situations.
func _arrangement_cost(cells: Array[Vector2i], context: Dictionary) -> int:
    # Gathering into a bridge line: cost is how far the Motes are from the line's
    # cells (each line cell used once). 0 means the line is formed.
    if context.has("bridge_targets"):
        return _min_assignment_cost(cells, context["bridge_targets"], 0, 0)

    var center: Vector2i = context["center"]
    var step_heading: Vector2i = context["heading"]
    var region: Dictionary = context["region"]
    var compact_zone: Dictionary = context.get("compact_zone", {})
    var cost := 0

    for cell in cells:
        var offset := cell - center
        cost += CENTER_WEIGHT * offset.length_squared()
        if not compact_zone.is_empty() and not compact_zone.has(cell):
            cost += COMPACT_PULL
        cost += AHEAD_WEIGHT * max(0, offset.x * step_heading.x + offset.y * step_heading.y)
        cost += WALL_WEIGHT * region[cell]

    for i in cells.size():
        for j in range(i + 1, cells.size()):
            var gap := _cell_gap(cells[i], cells[j]) - int(context["ideal_gap"])
            cost += SPACING_WEIGHT * gap * gap

    if not cells.has(center):
        cost += LEADER_WEIGHT

    return cost

# Cheapest way to pair the Motes' cells with the target cells (each target used
# once), as the sum of squared distances. `used` is a bit mask of the targets
# already taken. Fine for the few Motes this swarm has.
func _min_assignment_cost(cells: Array[Vector2i], targets: Array[Vector2i], i: int, used: int) -> int:
    if i == cells.size():
        return 0
    var lowest := 1 << 30
    for t in targets.size():
        if used & (1 << t) != 0:
            continue
        var cost := (cells[i] - targets[t]).length_squared() + _min_assignment_cost(cells, targets, i + 1, used | (1 << t))
        lowest = min(lowest, cost)
    return lowest

# Distance between two cells counted in rows + columns.
func _cell_gap(a: Vector2i, b: Vector2i) -> int:
    var d := a - b
    return abs(d.x) + abs(d.y)

# True if the Motes form ONE group: every Mote can reach every other through a
# chain of linked Motes (each link at most LINK_DISTANCE cells long).
func _is_linked(cells: Array[Vector2i]) -> bool:
    var reached := [0]
    var head := 0
    while head < reached.size():
        var current: int = reached[head]
        head += 1
        for other in cells.size():
            if not reached.has(other) and _cell_gap(cells[current], cells[other]) <= LINK_DISTANCE:
                reached.append(other)
    return reached.size() == cells.size()

# How many of a cell's four neighbors are blocked or outside the grid.
func _wall_contacts(cell: Vector2i) -> int:
    var contacts := 0
    for step in world.NEIGHBOR_STEPS:
        if not world.is_free(cell + step):
            contacts += 1
    return contacts

# ---------- Manual control ----------

# Returns exactly one cardinal direction, or (0, 0) for no input.
# Keys are checked in a fixed priority order (up, down, left, right) and the
# first one held wins, so diagonals are impossible and the result is always the
# same. If the winning direction is blocked, the group does not fall back to
# another held key.
func _read_direction() -> Vector2i:
    if Input.is_action_pressed("ui_up"):
        return Vector2i.UP
    if Input.is_action_pressed("ui_down"):
        return Vector2i.DOWN
    if Input.is_action_pressed("ui_left"):
        return Vector2i.LEFT
    if Input.is_action_pressed("ui_right"):
        return Vector2i.RIGHT
    return Vector2i.ZERO

# ---------- Drawing ----------

# Draws faint links between Motes that are close together (within LINK_DISTANCE),
# then the planned route. Drawn on the Swarm node, so the Motes appear
# on top of it and the obstacles on top of both. The links only show which Motes
# belong together. They do not imply a fixed shape.
func _draw() -> void:
    _draw_bridge_support()

    # Links are amber in BRIDGE mode so the line reads as one structure.
    var link_color := BRIDGE_COLOR if formation_mode == FormationMode.BRIDGE else LINK_COLOR
    var link_width := LINK_WIDTH + 2.0 if formation_mode == FormationMode.BRIDGE else LINK_WIDTH
    for i in motes.size():
        for j in range(i + 1, motes.size()):
            if _cell_gap(mote_cells[i], mote_cells[j]) <= LINK_DISTANCE:
                draw_line(motes[i].position, motes[j].position, link_color, link_width, true)

    _draw_route()

# BRIDGE feedback: the line the Motes are gathering into (outlined) and every
# hazard cell a Mote is currently standing over (filled amber, the supported
# crossing cell). Drawn under the Motes.
func _draw_bridge_support() -> void:
    if formation_mode != FormationMode.BRIDGE:
        return

    var size: float = world.cell_size
    if state == SwarmState.RECONFIGURING:
        for cell in bridge_targets:
            var rect := Rect2(Vector2(cell) * size, Vector2(size, size)).grow(-3.0)
            draw_rect(rect, BRIDGE_COLOR, false, 2.0)

    for mote in motes:
        var cell: Vector2i = world.world_to_cell(mote.position)
        if world.is_hazard(cell):
            var rect := Rect2(Vector2(cell) * size, Vector2(size, size))
            draw_rect(rect, Color(BRIDGE_COLOR, 0.35), true)
            draw_rect(rect.grow(-2.0), BRIDGE_COLOR, false, 2.0)

# The line follows the group CENTER, because the whole swarm travels along it.
# Only the route is drawn: no goal circle or radius ring.
func _draw_route() -> void:
    if route.is_empty():
        return

    var points := PackedVector2Array([world.cell_to_world(route_start)])
    for center in route:
        points.append(world.cell_to_world(center))

    draw_polyline(points, ROUTE_COLOR, 4.0, true)
    for point in points:
        draw_circle(point, 4.0, ROUTE_COLOR)
