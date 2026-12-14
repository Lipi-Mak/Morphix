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
# If neither works it reports NO_PATH and does not move.

const MOTE_SCENE := preload("res://mote.tscn")
const Pathfinder := preload("res://pathfinder.gd")

# Faint line joining Motes that are close together, so the group reads as one.
const LINK_COLOR := Color(0.35, 0.88, 1.0, 0.35)
const LINK_WIDTH := 6.0

# Planned group route: violet, distinct from cyan, yellow and green.
const ROUTE_COLOR := Color(0.65, 0.55, 0.98, 0.8)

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
enum FormationMode { FLEXIBLE, COMPACT }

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
const MAX_RECONFIG_STEPS := 8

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
        var arrangement := _best_arrangement(desired, step_heading, MOVE_COST, true)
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
    if not settled:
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
    var mode_name := "COMPACT" if formation_mode == FormationMode.COMPACT else "FLEXIBLE"
    var text := ""
    match state:
        SwarmState.IDLE:
            text = "IDLE"
        SwarmState.MANUAL:
            text = "MANUAL CONTROL"
        SwarmState.PLANNING:
            text = "PLANNING"
        SwarmState.RECONFIGURING:
            text = "RECONFIGURING -> COMPACT"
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
#   3. Neither works: NO_PATH.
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
        _fail(SwarmState.NO_PATH, "no flexible route, and a compact group does not fit around %s" % anchor_cell)
        return

    var compact_route: Array[Vector2i] = pathfinder.find_group_path(
        anchor_cell, world.goal_cell, count, COMPACT_RADIUS)
    compact_explored = pathfinder.explored_count
    if not pathfinder.path_found:
        _fail(SwarmState.NO_PATH, "no flexible route (%d explored) and no compact route (%d explored)" % [
            flexible_explored, compact_explored])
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

# One step of gathering into the COMPACT formation, using ordinary one-cell
# Mote steps (staggered glides, unique cells, never blocked or out of bounds).
# Moving is free here, so lagging Motes always close up; it ends when no step
# improves the arrangement. Then the swarm checks that it really is compact.
func _reconfigure_step() -> bool:
    var arrangement := _best_arrangement(anchor_cell, heading, 0)
    if not arrangement.is_empty() and arrangement != mote_cells:
        reconfig_steps += 1
        if reconfig_steps > MAX_RECONFIG_STEPS:
            _fail(SwarmState.STALLED, "reconfiguration into a compact formation did not finish")
            return false
        return _begin_step(anchor_cell, heading, arrangement)

    if _is_compact(mote_cells, anchor_cell):
        _set_state(SwarmState.NAVIGATING)
        print("Swarm planner: compact formation ready. Navigating.")
        return _choose_next_move()

    _fail(SwarmState.STALLED, "the Motes could not gather into a compact formation")
    return false

# True if every Mote is within COMPACT_RADIUS steps of the center (and so the
# group is one tight cluster).
func _is_compact(cells: Array[Vector2i], center: Vector2i) -> bool:
    var near: Array[Vector2i] = world.cells_near(center, COMPACT_RADIUS)
    for cell in cells:
        if not near.has(cell):
            return false
    return _is_linked(cells)

# ---------- Formation mode rules ----------

# The cohesion radius that is a HARD rule right now. COMPACT travel keeps every
# Mote within COMPACT_TRAVEL_RADIUS steps of the center (tighter than FLEXIBLE).
# While RECONFIGURING the wider flexible radius applies, so Motes that are
# farther away can step inward.
func _hard_radius() -> int:
    if formation_mode == FormationMode.COMPACT and state != SwarmState.RECONFIGURING:
        return COMPACT_TRAVEL_RADIUS
    return cohesion_radius

func _ideal_gap() -> int:
    return COMPACT_GAP if formation_mode == FormationMode.COMPACT else IDEAL_GAP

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
    for i in motes.size():
        for j in range(i + 1, motes.size()):
            if _cell_gap(mote_cells[i], mote_cells[j]) <= LINK_DISTANCE:
                draw_line(motes[i].position, motes[j].position, LINK_COLOR, LINK_WIDTH, true)

    _draw_route()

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
