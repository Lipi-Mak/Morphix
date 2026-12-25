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
# Scale: the swarm has `swarm_size` Motes (3 to 8, default 5). Up to
# `exact_search_max` Motes the best arrangement is found by trying every
# combination (exact). Above that a faster beam search with a polish pass is used
# (see _scalable_arrangement).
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
const SensorSuite := preload("res://sensor_suite.gd")
const Metrics := preload("res://metrics.gd")
const Dynamics := preload("res://dynamics.gd")
const CoordinationSpace := preload("res://coordination_space.gd")

# Faint line joining Motes that are close together, so the group reads as one.
const DEFAULT_LINK_COLOR := Color(0.35, 0.88, 1.0, 0.35)
const LINK_WIDTH := 6.0

# Planned group route: violet, distinct from cyan, yellow and green.
const DEFAULT_ROUTE_COLOR := Color(0.65, 0.55, 0.98, 0.8)

# BRIDGE formation: amber links, and amber highlights for the hazard cells the
# bridge currently stands on and for the line the Motes are forming.
const BRIDGE_COLOR := Color(1.0, 0.72, 0.25)

# Status label colors.
const STATUS_COLOR := Color(0.74, 0.85, 0.95)
const STATUS_GOOD_COLOR := Color(0.29, 0.87, 0.5)
const STATUS_BAD_COLOR := Color(1.0, 0.45, 0.45)
# REPLANNING is about the route, so it uses a pale violet next to the route color.
const STATUS_REPLAN_COLOR := Color(0.82, 0.74, 1.0)
# Sensor view colors (only drawn while the sensor view is on, key V): free ground is a soft
# mint, a solid obstacle is pink, a hazard is orange-red and a dynamic obstacle is the same
# pale blue-white as the highlight that marks a dynamic change.
const SENSOR_FREE_COLOR := Color(0.43, 0.91, 0.72)
const SENSOR_SOLID_COLOR := Color(1.0, 0.47, 0.78)
const SENSOR_HAZARD_COLOR := Color(1.0, 0.42, 0.24)
const SENSOR_DYNAMIC_COLOR := Color(0.91, 0.96, 1.0)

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

# Marks "no separate score center" for _best_arrangement.
const NO_SCORE_CENTER := Vector2i(-100000, -100000)

# ---- Formation modes ----
# FLEXIBLE: the default loose swarm. It spreads out (gap 2), may stand up to
#   `cohesion_radius` steps from the center, and when PLANNING it needs at least
#   FLEXIBLE_MIN_OPEN free cells in the 3 x 3 block around the center, so it
#   will not be routed through a 1-wide corridor.
# COMPACT: a tight cluster (gap 1). Planning only needs three free cells within
#   a radius of the center that holds a straight line of the swarm (so it fits a
#   1-wide corridor), and "is compact" means every Mote is within the smallest
#   radius that holds the swarm at that spot. While travelling, a Mote may trail
#   one step farther behind the center, so a line of Motes can follow its
#   leader around a corner one step at a time.
# BRIDGE: (a deliberate 2D grid abstraction, not a physics simulation of a real
#   bridge: see World.bridge_line_valid) a straight, contiguous line of Motes along the crossing direction. It
#   may stand over hazard cells as long as at least one Mote is on solid ground
#   (World.bridge_line_valid), so it can cross a gap of W cells with W + 1 Motes.
#   The whole line moves one cell at a time. It is only used when the world has
#   a hazard strip and neither FLEXIBLE nor COMPACT can reach the goal.
enum FormationMode { FLEXIBLE, COMPACT, BRIDGE }

# COMPACT radii depend on the swarm size (see _compact_plan_radius and
# _compact_radius_at). COMPACT_RADIUS is the smallest one.
const COMPACT_RADIUS := 1
const COMPACT_GAP := 1

# COMPACT mode only: penalty for each Mote outside the COMPACT_RADIUS zone around
# the center. It is larger than the movement and wall terms, so compactness wins
# whenever it is possible and cannot be lost to a tie-break.
const COMPACT_PULL := 10

# For COMPACT swarms with more Motes than this, the spacing term only discourages
# crowding, never stretching. A long swarm has to stretch into a line to pass a
# narrow corridor, and a two-sided term would punish exactly that.
const SPACING_TWO_SIDED_MAX := 4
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
#   SPAWN_FAILED   the requested number of Motes does not fit at the start (or is
#                  outside the supported range); no Motes exist, all input ignored
#   REPLANNING     a dynamic obstacle made the route invalid: the swarm has stopped
#                  and is choosing a strategy again; all input ignored
#   MOTE_FAILED    a Mote has just failed (Phase 13): the swarm has stopped and the
#                  failed Mote is shown for a moment; all input ignored
#   RECOVERING     the swarm recounts its active Motes, picks a new center if needed,
#                  closes up and then plans again with the Motes it has left; input ignored
# R cancels every state and restores the starting swarm (and checks the spawn again).
enum SwarmState {
    IDLE,
    MANUAL,
    PLANNING,
    RECONFIGURING,
    NAVIGATING,
    SUCCESS,
    NO_PATH,
    STALLED,
    SPAWN_FAILED,
    REPLANNING,
    MOTE_FAILED,
    RECOVERING
}
# Phase 13. How long MOTE_FAILED lasts (so the failure can be seen and read), and how long
# RECOVERING waits before it starts closing up.
const FAILED_PAUSE := 0.8
const RECOVER_PAUSE := 0.6
# Closing up after a failure gives up after this many steps (one more per Mote, like the
# other limits that grow with the swarm).
const MAX_RECOVERY_STEPS := 10
# How far from the old center a new center is looked for when the center cell itself failed.
const RECENTER_SEARCH_RADIUS := 2
# A swarm with fewer active Motes than this cannot go on (one Mote is not a swarm).
const MIN_ACTIVE_MOTES := 2
# How long REPLANNING lasts before the new strategy is chosen, in seconds, so the
# invalidated route can be seen. A little longer than PLANNING_PAUSE.
const REPLAN_PAUSE := 0.8

# How long PLANNING lasts, in seconds, so the status can be read. The planner
# itself is instant.
const PLANNING_PAUSE := 0.4

# If reconfiguring has not finished after this many steps it gives up. Each Mote
# beyond three adds a few steps to the limit (see _reconfig_limit).
const MAX_RECONFIG_STEPS := 12

# ---- Swarm size and the starting arrangement ----
const SWARM_MIN := 3
const SWARM_MAX := 8

# The starting arrangement takes the first `swarm_size` offsets of this list,
# around World.start_cell. 3 Motes: a line. 4: a T. 5: a plus-shaped cross.
# 6 to 8: it grows into a rounded 3 x 3 cluster.
const SPAWN_PATTERN: Array[Vector2i] = [
    Vector2i(-1, 0),
    Vector2i(0, 0),
    Vector2i(1, 0),
    Vector2i(0, -1),
    Vector2i(0, 1),
    Vector2i(-1, 1),
    Vector2i(1, 1),
    Vector2i(-1, -1)
]

# If the pattern does not fit around the start (a wall is in the way), the swarm
# takes the closest free cells within this many steps of the start instead.
const SPAWN_SEARCH_RADIUS := 2

# One soft accent per Mote (ring color), so a bigger swarm can be told apart.
# Subtle on purpose: the fill color still shows the state.
const ACCENT_COLORS: Array[Color] = [
    Color("#FFB3C7"),
    Color("#A8F0C6"),
    Color("#C9B8FF"),
    Color("#FFD0A6"),
    Color("#A6DCFF"),
    Color("#FFF0A0"),
    Color("#FF9E9E"),
    Color("#9EF0E8")
]

# Staggered starts: the whole stagger of one step never exceeds this many
# seconds, so a big swarm does not become slow.
const MAX_STAGGER_TOTAL := 0.12

# ---- Scalable assignment limits ----
# The beam search keeps this many partial arrangements per level, and the polish
# pass runs at most POLISH_PASSES sweeps. Both keep the cost bounded. A wider beam
# finds better arrangements but costs more (width 1 is plain greedy).
const BEAM_WIDTH := 60
const POLISH_PASSES := 4

# BRIDGE: how far from the group center a start line is searched, how many extra
# cells (beyond cohesion_radius) the Motes may use while gathering into the line,
# and how many Motes are tried when explaining "not enough Motes".
const BRIDGE_START_SEARCH_RADIUS := 2
const BRIDGE_GATHER_EXTRA := 2
const BRIDGE_MAX_MOTES_CHECK := 10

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

# How many Motes the swarm has. Supported: SWARM_MIN to SWARM_MAX (3 to 8). A
# value outside that range is not clamped: the swarm shows SPAWN FAILED. The
# default is 5, a small plus-shaped cross.
@export var swarm_size := 5:
    set = _set_swarm_size

# Optional custom starting arrangement, as offsets from World.start_cell. Leave
# it empty to use the built-in pattern (SPAWN_PATTERN). If set, it must have
# exactly `swarm_size` entries. Used ONLY for the starting arrangement and after
# R. It is not a formation: once the swarm moves, the Motes take other cells.
@export var spawn_offsets: Array[Vector2i] = []

# Up to this many Motes the arrangement search is exact (it tries every
# combination). Above it the faster scalable method is used. Set it to 0 to force
# the scalable method for any size.
@export var exact_search_max := 4

# Multi-swarm configuration is inert for the normal single-swarm scene.
var swarm_id := ""
var identity_color := Color("#59E1FF")
var route_color := DEFAULT_ROUTE_COLOR
var link_color := DEFAULT_LINK_COLOR
var configured_start_cell := Vector2i(-1, -1)
var configured_goal_cell := Vector2i(-1, -1)
var coordinator_controlled := false
var _single_swarm_size := 5
var formation_preference := "AUTO"
var mission_configuration: Dictionary = {}
var coordination_reservations: Array[Vector2i] = []
var coordination_blocked_last := false
var conflict_wait_count := 0
var _navigation_space
var _visual_time := 0.0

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

# True while the Motes, now back on solid ground after crossing a hazard, are
# reorganizing from the bridge line into a FLEXIBLE or COMPACT formation around
# the goal. GOAL REACHED is only shown once that formation has settled.
var finishing_bridge := false

# The group route, as CENTER cells. `route` holds the centers still to visit
# AFTER `route_start`; `route_index` is the next one. route_start is kept so the
# whole route can be drawn.
var route: Array[Vector2i] = []
var route_index := 0
var route_start := Vector2i.ZERO

# Space was pressed; planning starts at the next cell boundary so the group
# never plans from a half-way position.
var navigate_requested := false
var _manual_direction_request := Vector2i.ZERO
var _manual_mote_id := -1
var _individual_manual_move := false
var selected_mote_id := -1

var pathfinder
var metrics
var status_label: Label
var count_label: Label

# Why the spawn failed, or "" if it did not (see _plan_spawn).
var spawn_problem := ""

# For the BRIDGE gathering: which line cell each Mote is heading for (same order
# as `motes`). Fixed when the bridge is planned.
var bridge_assignment: Array[Vector2i] = []

# ---- Mission clock, dynamic obstacles and replanning ----
# A mission starts when Space starts planning and ends at SUCCESS, NO_PATH or STALLED
# (or R). `mission_time` is its clock in seconds. Everything below is measured by the
# swarm itself: nothing here is estimated.
var mission_active := false
var mission_time := 0.0
# Committed one-cell steps of the group center during the mission.
var mission_steps := 0
# How many times the swarm stopped and chose a strategy again.
var replan_count := 0
# True once the route the mission started with became invalid.
var route_invalidated := false
# The strategy chosen by the most recent replan ("" if none, or if it ended in NO_PATH).
var replacement_strategy := ""
# One entry per replan: {index, time, changed, blocked_at, from_strategy, to_strategy,
# outcome, old_route_remaining, new_route_length, explored}.
var replan_log: Array[Dictionary] = []
# While REPLANNING: the route that became invalid (drawn faded red) and the first
# center on it that no longer works.
var invalid_route: Array[Vector2i] = []
var invalid_cell := Vector2i(-1, -1)
var replan_time_left := 0.0
# A dynamic obstacle changed since the swarm last looked at its route.
var _layout_dirty := false
var _changed_ids: Array = []
var _replan_from_strategy := ""
# The test key (T) was pressed and has not been used yet.
var _test_key_queued := false
var _test_key_was_down := false
# The drawing layer above the obstacles (see _ready).
var _overlay: Node2D

# ---- Mote failure and recovery (Phase 13) ----
# A failed Mote leaves the lists of ACTIVE Motes (`motes`, `mote_cells`, `pending_cells`), so
# every strategy, the group search and the sensors work with the smaller swarm without special
# cases. It stays on screen (dimmed, red ring and cross) in `failed_motes`, and its cell is a
# blocked cell in the world (role "failed_mote"), so no Mote ever enters it. Only R brings it back.
var failed_motes: Array[Node2D] = []
# Everything that failed, in order: {index, mote_id, cell, time, trigger, active_before,
# active_after, anchor, state_before, strategy_before, formation_before, old_route_remaining}.
var failure_log: Array[Dictionary] = []
# One entry per recovery: {index, mote_id, active, anchor_before, anchor_after, recovery_steps,
# from_strategy, to_strategy, outcome, new_route_length, explored}.
var recovery_log: Array[Dictionary] = []
var failure_count := 0
var recovery_count := 0
# True while a failure is being handled or the swarm is not complete any more.
var degraded := false
# Failure events that already fired ("index"), and events that are due but waiting for the
# swarm to stand still on cell centers.
var _failure_fired: Dictionary = {}
var _failure_pending: Dictionary = {}
var _failure_key_queued := false
var _failure_key_was_down := false
# Every press of F that is waiting for a safe cell boundary: the mission time of the press (0.0 in
# manual mode, which has no mission clock). F is a global key, it does not depend on the scenario.
var _manual_failure_requests: Array[float] = []
# True while a due failure (F or scheduled) has to wait because failing that Mote now would leave
# the bridge line over the hazard broken. `failure_deferred` counts how many times that happened.
var failure_waiting := false
var failure_deferred := 0
# Set when the failure happened while driving by hand (recovery then ends in IDLE, no mission is
# started) or while the swarm was leaving a bridge (recovery then finishes the bridge exit).
var _recovery_manual := false
var _recovery_finishing_bridge := false
var failed_time_left := 0.0
var recover_time_left := 0.0
var _recovery_steps := 0
var _recovery_from_strategy := ""
var _recovery_anchor_before := Vector2i.ZERO
var _recovery_centered := false

# ---- Sensors (Phase 12) ----
# A simplified model: ONE sensor suite at the swarm center (see sensor_suite.gd). It scans
# the grid along short straight rays and along the next few cells of the route. The
# planner still reads the whole map. What the sensors add is a LOCAL warning: a route
# cell that is no longer free is noticed within `sensing_range` cells and the swarm
# stops at the next cell boundary and replans, even if nothing told it the world changed.
#
# `sensors_enabled` switches the sensing and this safety behavior (off = exactly the
# Phase 11 behavior). The V key only shows or hides the sensor view.
@export var sensors_enabled := true
# How far each ray reaches, in cells (typically 3 to 5).
@export_range(1, 8) var sensing_range := 4:
    set = _set_sensing_range
# Also scan the four diagonals.
@export var sensor_diagonals := false:
    set = _set_sensor_diagonals

var sensor_suite
# The latest reading (see SensorSuite for the format), {} while the sensors are off.
var sensor_reading: Dictionary = {}
# What the sensor status says: SENSOR OFF, SENSOR ACTIVE, OBSTACLE DETECTED, HAZARD
# DETECTED or PATH CLEAR.
var sensor_status := "SENSOR OFF"
# Show the rays and detected cells, and the small sensor label (key V). Display only.
var sensor_view := false
# How many times the sensors found the route blocked (this mission). Measured.
var sensor_warnings := 0
var sensor_label: Label
var _sensor_alert := ""
var _view_key_was_down := false
# Who noticed the blocked route: "signal" (the world said it changed) or "sensor" (only
# the local scan saw it), and what the sensors saw, for the replan log.
var _replan_cause := ""
var _replan_sensed: Dictionary = {}
# What the sensors were looking at when the swarm stopped, shown while REPLANNING (by then
# the route has been cleared, so a fresh scan has no route cell to point at).
var _replan_focus: Dictionary = {}

@onready var world: Node2D = $"../World"

func _ready() -> void:
    pathfinder = Pathfinder.new(world)
    sensor_suite = SensorSuite.new(world, sensing_range, sensor_diagonals)
    metrics = Metrics.new()
    _navigation_space = world

    # Small status text in the free strip below the grid, and the swarm count
    # at the right-hand end of the same strip.
    status_label = Label.new()
    status_label.add_theme_font_size_override("font_size", 14)
    status_label.add_theme_constant_override("outline_size", 4)
    status_label.add_theme_color_override("font_outline_color", Color("#08111F"))
    status_label.add_theme_stylebox_override("normal", _label_plate(Color("#10213A"), Color("#416283")))
    status_label.visible = false
    add_child(status_label)

    count_label = Label.new()
    count_label.size = Vector2(1136, 20)
    count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    count_label.add_theme_font_size_override("font_size", 14)
    count_label.add_theme_constant_override("outline_size", 4)
    count_label.add_theme_color_override("font_outline_color", Color("#08111F"))
    count_label.add_theme_stylebox_override("normal", _label_plate(Color("#10213A"), Color("#294967")))
    count_label.visible = false
    add_child(count_label)

    _place_labels()

    # The invalidated route and its blocked-cell marker are drawn on a layer ABOVE the
    # obstacles: the obstacle that blocked the route sits exactly on that cell and
    # would otherwise cover the marker.
    _overlay = Node2D.new()
    _overlay.z_index = 10
    _overlay.draw.connect(_draw_overlay)
    add_child(_overlay)

    # A small label for the sensor view, in the top-left corner of the grid, hidden
    # until the view is switched on.
    sensor_label = Label.new()
    sensor_label.position = Vector2(6, 6)
    sensor_label.z_index = 11
    sensor_label.visible = false
    sensor_label.add_theme_font_size_override("font_size", 12)
    var plate := StyleBoxFlat.new()
    plate.bg_color = Color(0.06, 0.09, 0.15, 0.82)
    plate.set_corner_radius_all(6)
    plate.content_margin_left = 8
    plate.content_margin_right = 8
    plate.content_margin_top = 3
    plate.content_margin_bottom = 3
    sensor_label.add_theme_stylebox_override("normal", plate)
    add_child(sensor_label)

    # A changed layout makes any plan and any Mote position suspect: start over
    # (this also checks again that the swarm fits at the start).
    world.layout_changed.connect(_on_layout_changed)
    world.dynamic_changed.connect(_on_dynamic_changed)

    reset_formation()

func configure_multi_swarm(id: String, start: Vector2i, goal: Vector2i, color: Color, p_route_color: Color, p_size: int = 5) -> void:
    if swarm_id == "":
        _single_swarm_size = swarm_size
    swarm_id = id
    configured_start_cell = start
    configured_goal_cell = goal
    identity_color = color
    route_color = p_route_color
    link_color = Color(color, 0.42)
    swarm_size = p_size
    coordinator_controlled = true
    set_physics_process(false)
    if is_node_ready():
        reset_formation("SCENARIO_CHANGED")

func clear_multi_swarm_configuration() -> void:
    swarm_id = ""
    configured_start_cell = Vector2i(-1, -1)
    configured_goal_cell = Vector2i(-1, -1)
    identity_color = Color("#59E1FF")
    route_color = DEFAULT_ROUTE_COLOR
    link_color = DEFAULT_LINK_COLOR
    coordinator_controlled = false
    swarm_size = _single_swarm_size
    clear_coordination_reservations()
    set_physics_process(true)
    if is_node_ready():
        reset_formation("SCENARIO_CHANGED")

func _mission_start_cell() -> Vector2i:
    return configured_start_cell if configured_start_cell != Vector2i(-1, -1) else world.start_cell

func _mission_goal_cell() -> Vector2i:
    if coordinator_controlled:
        return configured_goal_cell
    return configured_goal_cell if configured_goal_cell != Vector2i(-1, -1) else world.goal_cell

func set_coordination_reservations(cells: Array[Vector2i]) -> void:
    coordination_reservations = cells.duplicate()
    if coordination_reservations.is_empty():
        _navigation_space = world
        pathfinder = Pathfinder.new(world)
    else:
        _navigation_space = CoordinationSpace.new(world, coordination_reservations)
        pathfinder = Pathfinder.new(_navigation_space)

func clear_coordination_reservations() -> void:
    set_coordination_reservations([])

func set_multi_label_layout(left: float, width: float) -> void:
    if status_label == null or count_label == null:
        return
    status_label.position = Vector2(left, world.rows * world.cell_size)
    count_label.position = Vector2(left, world.rows * world.cell_size + 20)
    count_label.size = Vector2(width, 20)
    count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT

func state_name() -> String:
    return SwarmState.keys()[state]

func coordinator_tick(delta: float) -> void:
    _physics_tick(delta, false)

func apply_mission_configuration(configuration: Dictionary) -> void:
    formation_preference = str(configuration.get("formation_preference", "AUTO"))
    mission_configuration = configuration.duplicate(true)
    sensors_enabled = bool(configuration.get("sensors_enabled", sensors_enabled))
    sensing_range = int(configuration.get("sensor_range", sensing_range))
    sensor_view = bool(configuration.get("sensor_visualization", sensor_view))
    if configuration.has("swarm_size") and not coordinator_controlled:
        swarm_size = int(configuration["swarm_size"])

func clear_mission_configuration() -> void:
    formation_preference = "AUTO"
    mission_configuration = {}

func block_navigation_input() -> void:
    navigate_requested = false

func request_navigation() -> void:
    if coordinator_controlled and (configured_goal_cell == Vector2i(-1, -1) or not world.in_bounds(configured_goal_cell) or world.is_blocked(configured_goal_cell) or world.is_hazard(configured_goal_cell)):
        return
    if _accepts_input():
        navigate_requested = true

func request_manual_direction(direction: Vector2i) -> void:
    if direction.x == 0 and direction.y == 0:
        return
    request_manual_direction_for_mote(direction, -1)

func request_manual_direction_for_mote(direction: Vector2i, mote_id: int) -> void:
    if direction.x == 0 and direction.y == 0 or not _accepts_input():
        return
    _manual_direction_request = direction
    _manual_mote_id = mote_id

func set_selected_mote(mote_id: int) -> void:
    selected_mote_id = mote_id
    for mote in motes:
        mote.set_selected(mote.mote_id == mote_id)
    for mote in failed_motes:
        mote.set_selected(mote.mote_id == mote_id)

func clear_selected_mote() -> void:
    set_selected_mote(-1)

func request_conflict_replan() -> void:
    if state == SwarmState.NAVIGATING or state == SwarmState.RECONFIGURING:
        invalid_cell = route[route_index] if route_index < route.size() else _mission_goal_cell()
        _begin_replanning("swarm_conflict")

# The grid can change size while the game runs (demo_large_map). The labels sit in
# the free strip just below the grid, wherever its bottom edge is.
func _place_labels() -> void:
    var strip_top: float = world.rows * world.cell_size
    status_label.position = Vector2(8, strip_top)
    count_label.position = Vector2(8, strip_top)

func _label_plate(fill: Color, border: Color) -> StyleBoxFlat:
    var plate := StyleBoxFlat.new()
    plate.bg_color = Color(fill, 0.82)
    plate.border_color = Color(border, 0.85)
    plate.set_border_width_all(1)
    plate.set_corner_radius_all(6)
    plate.content_margin_left = 8
    plate.content_margin_right = 8
    plate.content_margin_top = 2
    plate.content_margin_bottom = 2
    return plate

func _on_layout_changed() -> void:
    _place_labels()
    reset_formation("SCENARIO_CHANGED")

# A cell is CELL_SIZE_DESIGN px on the default map. Sizes drawn here (link and route
# widths) were designed for that and scale with the real cell size.
const CELL_SIZE_DESIGN := 48.0

func _cell_scale() -> float:
    return world.cell_size / CELL_SIZE_DESIGN

func _set_swarm_size(value: int) -> void:
    if value == swarm_size:
        return
    swarm_size = value
    # Before the node is ready, _ready's reset_formation handles it.
    if is_node_ready():
        reset_formation()

# ---------- Spawning ----------

# The starting cells for `swarm_size` Motes (same order as `motes`), or an empty
# array with `spawn_problem` set to the reason. It never changes the requested
# number and never produces overlapping, blocked, hazard or disconnected Motes.
func _plan_spawn() -> Array[Vector2i]:
    spawn_problem = ""
    var none: Array[Vector2i] = []

    if swarm_size < SWARM_MIN or swarm_size > SWARM_MAX:
        spawn_problem = "swarm size %d is outside the supported range %d to %d" % [swarm_size, SWARM_MIN, SWARM_MAX]
        return none

    var wanted: Array[Vector2i] = []
    if spawn_offsets.is_empty():
        for k in swarm_size:
            wanted.append(_mission_start_cell() + SPAWN_PATTERN[k])
    else:
        if spawn_offsets.size() != swarm_size:
            spawn_problem = "spawn_offsets has %d entries but swarm_size is %d" % [spawn_offsets.size(), swarm_size]
            return none
        for offset in spawn_offsets:
            wanted.append(_mission_start_cell() + offset)

    if _spawn_cells_ok(wanted):
        return wanted

    # The built-in pattern may hit a wall: take the closest free cells instead.
    var near: Array[Vector2i] = _navigation_space.cells_near(_mission_start_cell(), SPAWN_SEARCH_RADIUS)
    if spawn_offsets.is_empty() and near.size() >= swarm_size:
        var closest: Array[Vector2i] = []
        for k in swarm_size:
            closest.append(near[k])
        if _spawn_cells_ok(closest):
            return closest

    spawn_problem = "%d Motes do not fit around the start cell %s (only %d free cells within %d steps)" % [
        swarm_size, _mission_start_cell(), near.size(), SPAWN_SEARCH_RADIUS]
    return none

# Every cell free ground, all different, inside the start's cohesion region, and
# the Motes connected as one group.
func _spawn_cells_ok(cells: Array[Vector2i]) -> bool:
    var region: Array[Vector2i] = _navigation_space.cells_near(_mission_start_cell(), cohesion_radius)
    var seen := {}
    for cell in cells:
        if not _navigation_space.is_free(cell) or not region.has(cell) or seen.has(cell):
            return false
        seen[cell] = true
    return _is_linked(cells)

# Makes exactly `count` Motes exist (replacing them if the count changed), each
# with its own accent color.
func _ensure_motes(count: int) -> void:
    if motes.size() == count and failed_motes.is_empty():
        # Same Motes, but the cells may have changed size (demo_large_map).
        for mote in motes:
            mote.set_cell_scale(world.cell_size)
            mote.idle_color = identity_color
            mote.moving_color = identity_color.lightened(0.22)
            mote.accent_color = identity_color.lightened(0.35)
        return
    _remove_all_motes()
    for i in count:
        var mote: Node2D = MOTE_SCENE.instantiate()
        mote.setup(world)
        mote.speed *= glide_speed_scale
        mote.idle_color = identity_color
        mote.moving_color = identity_color.lightened(0.22)
        mote.accent_color = identity_color.lightened(0.35)
        mote.mote_id = i
        add_child(mote)
        motes.append(mote)

func _remove_all_motes() -> void:
    for mote in motes:
        remove_child(mote)
        mote.queue_free()
    motes.clear()
    for mote in failed_motes:
        if is_instance_valid(mote):
            remove_child(mote)
            mote.queue_free()
    failed_motes.clear()

# ---------- Per-frame control ----------

func _physics_process(delta: float) -> void:
    _physics_tick(delta, true)

func _physics_tick(delta: float, read_input: bool) -> void:
    _visual_time += delta
    if read_input and Input.is_action_just_pressed("reset"):
        reset_formation()
        return

    # V shows or hides the sensor view (display only, never changes behavior).
    if read_input:
        var view_key_down := Input.is_physical_key_pressed(KEY_V)
        if view_key_down and not _view_key_was_down:
            toggle_sensor_view()
        _view_key_was_down = view_key_down

    # With no Motes there is nothing to simulate; only R (above) does anything.
    if state == SwarmState.SPAWN_FAILED:
        return

    # Space only counts in states that accept input (not while planning,
    # reconfiguring or navigating).
    var mission_control := get_parent().get_parent().get_node_or_null("MissionControl")
    var navigation_blocked: bool = mission_control != null and mission_control.navigation_suppressed()
    if read_input and Input.is_action_just_pressed("navigate") and _accepts_input() and not navigation_blocked:
        navigate_requested = true

    _update_mission_and_dynamics(delta)
    _update_failure_triggers()
    if sensor_view:
        _refresh_sensor_reading()

    # A failure waiting to happen is applied only when every Mote stands on a cell center.
    # While the swarm is gliding that moment comes at the top of _choose_next_move. In the
    # states that do not call it (planning, replanning, a failure already being handled) the
    # swarm is standing still, so it can be applied here.
    if not moving and _has_pending_failures() and _applies_failures_here():
        if _apply_pending_failures():
            return

    if moving:
        _advance_move(delta)
    elif state == SwarmState.PLANNING:
        _tick_planning(delta)
    elif state == SwarmState.REPLANNING:
        _tick_replanning(delta)
    elif state == SwarmState.MOTE_FAILED:
        _tick_mote_failed(delta)
    elif state == SwarmState.RECOVERING:
        _tick_recovering(delta)
    else:
        _choose_next_move()

    # Redraw presentation-only links and route animation.
    queue_redraw()

# Arrow keys and Space are only accepted in these states.
func _accepts_input() -> bool:
    return state == SwarmState.IDLE or state == SwarmState.MANUAL \
        or state == SwarmState.SUCCESS or state == SwarmState.NO_PATH \
        or state == SwarmState.STALLED

# Puts the swarm back at its starting arrangement, FLEXIBLE and IDLE, with no
# move pending. It cancels every state: planning, reconfiguring and navigating.
# It also checks again that `swarm_size` Motes fit at the start: if they do not,
# no Motes are created and the state is SPAWN_FAILED with the reason.
# Works even if a move is in progress.
func reset_formation(reset_reason := "RESET") -> void:
    moving = false
    anchor_cell = _mission_start_cell()
    pending_anchor = anchor_cell
    heading = Vector2i.RIGHT
    settled = true
    regroup_steps = 0
    reconfig_steps = 0
    planning_time_left = 0.0
    navigate_requested = false
    formation_mode = FormationMode.FLEXIBLE
    strategy_name = ""
    bridge_targets.clear()
    bridge_assignment.clear()
    finishing_bridge = false
    _clear_route()
    _reset_mission(reset_reason)
    _reset_failures()
    world.reset_dynamics()

    var spawn_cells := _plan_spawn()
    if spawn_problem != "":
        _remove_all_motes()
        mote_cells.clear()
        pending_cells.clear()
        status_note = spawn_problem
        _set_state(SwarmState.SPAWN_FAILED)
        print("Swarm: SPAWN FAILED - %s." % spawn_problem)
        queue_redraw()
        return

    _ensure_motes(swarm_size)
    mote_cells = spawn_cells
    pending_cells = mote_cells.duplicate()
    for i in motes.size():
        motes[i].place_at(world.cell_to_world(mote_cells[i]))
    # The start arrangement is the intended look, so it is not reshuffled until
    # the swarm actually moves.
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

    if mission_active and pending_anchor != anchor_cell:
        mission_steps += 1
        if metrics != null:
            var movement_kind := "NAVIGATION" if state == SwarmState.NAVIGATING else ("RECOVERY" if state == SwarmState.RECOVERING else "RECONFIGURATION")
            metrics.record_movement(movement_kind, strategy_name)
    anchor_cell = pending_anchor
    mote_cells = pending_cells.duplicate()
    moving = false
    settled = _individual_manual_move
    _individual_manual_move = false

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
    if state == SwarmState.SPAWN_FAILED:
        return false

    # Every Mote is on a cell center here: the safe moment for a failure that is due.
    if _has_pending_failures() and _apply_pending_failures():
        return false

    # A dynamic obstacle changed. Every Mote is on a cell center here, so this is the
    # safe moment to look at the route. If it no longer works the swarm stays where it
    # is and plans again.
    _refresh_sensor_reading()
    if _layout_dirty:
        _layout_dirty = false
        if _plan_is_invalid():
            _begin_replanning("dynamic")
            return false
    # The sensors see a route cell ahead that is not free ground (or a hazard, unless the
    # swarm is a bridge), even though nothing signalled a change: stop and plan again.
    # A route the sensors find clear is left alone.
    if _sensor_route_blocked():
        invalid_cell = sensor_reading["route"]["cell"]
        _begin_replanning("sensor")
        return false

    # A Space press starts planning, but only from a state that accepts input.
    if navigate_requested:
        navigate_requested = false
        if _accepts_input():
            _start_planning()
            return false

    if state == SwarmState.PLANNING or state == SwarmState.MOTE_FAILED:
        return false
    if state == SwarmState.RECOVERING:
        return _recovery_step()
    if state == SwarmState.RECONFIGURING:
        return _reconfigure_step()
    if _manual_mote_id >= 0:
        var individual_direction := _manual_direction_request
        _manual_direction_request = Vector2i.ZERO
        var individual_id := _manual_mote_id
        _manual_mote_id = -1
        return _attempt_individual_manual_move(individual_id, individual_direction)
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
        var direction := _manual_direction_request
        _manual_direction_request = Vector2i.ZERO
        if direction == Vector2i.ZERO and not coordinator_controlled:
            direction = _read_direction()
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
            coordination_blocked_last = false
            regroup_steps = 0
            if state == SwarmState.NAVIGATING:
                route_index += 1
            else:
                _enter_manual()
            return _begin_step(desired, step_heading, arrangement)

        if coordination_blocked_last:
            conflict_wait_count += 1
            status_note = "WAITING FOR SWARM" if swarm_id == "" else "SWARM %s WAITING" % swarm_id
            if metrics != null:
                metrics.record_conflict_wait()
            return false

        if metrics != null and state == SwarmState.NAVIGATING:
            metrics.record_blocked_attempt("AUTONOMOUS")
        elif metrics != null and state == SwarmState.MANUAL:
            metrics.record_blocked_attempt("MANUAL")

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
        # If the advance was refused because Motes lag too far behind (not because
        # the next center is blocked), catch up toward that next center. The hard
        # rules still belong to the current center, so this is as safe as before.
        var catch_up_center := anchor_cell
        if wants_advance and _navigation_space.is_free(desired):
            catch_up_center = desired
        var arrangement := _best_arrangement(anchor_cell, heading, 0, false, catch_up_center)
        if not arrangement.is_empty() and arrangement != mote_cells:
            if wants_advance:
                regroup_steps += 1
                if regroup_steps > _regroup_limit():
                    _fail(SwarmState.STALLED, "the Motes could not keep up with the route")
                    return false
            return _begin_step(anchor_cell, heading, arrangement)
        settled = true

    # 4. Nothing to do. Say how a route or a manual drive ended.
    if state == SwarmState.NAVIGATING:
        if wants_advance:
            _fail(SwarmState.STALLED, "the Motes could not keep up with the route")
        elif formation_mode == FormationMode.BRIDGE:
            # The bridge line has arrived. It is not the final formation: leave
            # the straight line and settle into a FLEXIBLE or COMPACT group.
            return _finish_bridge()
        else:
            _set_state(SwarmState.SUCCESS)
            if metrics != null:
                metrics.finish("SUCCESS", mission_time, motes.size())
            print("Swarm: GOAL REACHED, center at %s, Motes at %s." % [anchor_cell, mote_cells])
    elif state == SwarmState.MANUAL:
        _set_state(SwarmState.IDLE)
    return false

func _manual_input_enabled() -> bool:
    # Manual formation control is available before launch. Launch remains a
    # separate action that validates destinations and starts automatic routing.
    return true

func _attempt_individual_manual_move(mote_id: int, direction: Vector2i) -> bool:
    var index := -1
    for i in motes.size():
        if motes[i].mote_id == mote_id:
            index = i
            break
    if index < 0 or direction == Vector2i.ZERO:
        return false
    var target := mote_cells[index] + direction
    if not _navigation_space.in_bounds(target) or not _navigation_space.is_free(target):
        coordination_blocked_last = _navigation_space.in_bounds(target) and not world.is_blocked(target) and not world.is_hazard(target)
        if metrics != null:
            metrics.record_blocked_attempt("MANUAL")
        return false
    if mote_cells.has(target):
        coordination_blocked_last = false
        if metrics != null:
            metrics.record_blocked_attempt("MANUAL")
        return false
    var new_cells: Array[Vector2i] = mote_cells.duplicate()
    new_cells[index] = target
    coordination_blocked_last = false
    _enter_manual()
    _individual_manual_move = true
    return _begin_step(anchor_cell, direction, new_cells)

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
    if new_state != SwarmState.NO_PATH and new_state != SwarmState.STALLED \
            and new_state != SwarmState.SPAWN_FAILED and new_state != SwarmState.REPLANNING \
            and new_state != SwarmState.MOTE_FAILED and new_state != SwarmState.RECOVERING:
        status_note = ""
    if new_state == SwarmState.IDLE or new_state == SwarmState.MANUAL or new_state == SwarmState.SUCCESS \
            or new_state == SwarmState.NO_PATH or new_state == SwarmState.STALLED \
            or new_state == SwarmState.SPAWN_FAILED:
        mission_active = false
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
        SwarmState.SPAWN_FAILED:
            text = "SPAWN FAILED"
        SwarmState.REPLANNING:
            text = "REPLANNING"
        SwarmState.MOTE_FAILED:
            text = "MOTE FAILED"
        SwarmState.RECOVERING:
            text = "RECOVERING"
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
    elif state == SwarmState.NO_PATH or state == SwarmState.STALLED or state == SwarmState.SPAWN_FAILED:
        color = STATUS_BAD_COLOR
    elif state == SwarmState.REPLANNING or state == SwarmState.RECOVERING:
        color = STATUS_REPLAN_COLOR
    elif state == SwarmState.MOTE_FAILED:
        color = STATUS_BAD_COLOR
    status_label.add_theme_color_override("font_color", color)

    # The swarm count and the formation mode, small and always visible.
    if count_label != null:
        count_label.text = _count_text()
        count_label.add_theme_color_override("font_color", STATUS_BAD_COLOR if state == SwarmState.SPAWN_FAILED else STATUS_COLOR)

func _count_text() -> String:
    if state == SwarmState.SPAWN_FAILED:
        return "%d MOTES REQUESTED" % swarm_size
    var mode_name := "FLEXIBLE"
    if formation_mode == FormationMode.COMPACT:
        mode_name = "COMPACT"
    elif formation_mode == FormationMode.BRIDGE:
        mode_name = "BRIDGE"
    var text := "%d MOTES  %s" % [motes.size(), mode_name]
    if swarm_id != "":
        text = "SWARM %s   %s" % [swarm_id, text]
    if not failed_motes.is_empty():
        text = "%d OF %d MOTES  %s" % [motes.size(), motes.size() + failed_motes.size(), mode_name]
    if replan_count > 0:
        text += "   REPLANS %d" % replan_count
    if failure_waiting:
        text += "   FAILURE QUEUED"
    var title: String = world.scenario_definition.get("title", "")
    if title != "":
        text = title + "   " + text
    return text

func _formation_name() -> String:
    if formation_mode == FormationMode.COMPACT:
        return "COMPACT"
    if formation_mode == FormationMode.BRIDGE:
        return "BRIDGE"
    return "FLEXIBLE"

# Enters NO_PATH or STALLED. Nothing moves: `settled` is set so the swarm does
# not tidy its arrangement either, and the current safe arrangement is kept.
func _fail(failure_state: SwarmState, reason: String) -> void:
    status_note = reason
    _set_state(failure_state)
    settled = true
    if metrics != null:
        metrics.finish(SwarmState.keys()[failure_state], mission_time, motes.size())
    print("Swarm: %s - %s." % ["NO PATH" if failure_state == SwarmState.NO_PATH else "STALLED", reason])
    queue_redraw()

# ---------- Strategy planner ----------

func _start_planning() -> void:
    flexible_explored = 0
    compact_explored = 0
    bridge_explored = 0
    _clear_route()
    _reset_mission()
    mission_active = true
    if metrics != null:
        metrics.start_mission(world.scenario, world.scenario_definition.get("title", ""), motes.size(), sensing_range, mission_configuration)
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
    # The planner looks at the world as it is right now, so any change that was
    # waiting to be looked at is covered.
    _layout_dirty = false

    # A Mote standing over a hazard cell is held up only by the bridge line. FLEXIBLE
    # and COMPACT groups spread over solid ground, so they cannot take over from here
    # (even if the line's front cell is on solid ground). Only a bridge can continue.
    if _any_mote_over_hazard():
        print("Swarm planner: a Mote is standing over the hazard, so only a BRIDGE can continue.")
        _try_bridge("a Mote is standing over the hazard")
        return

    if formation_preference == "BRIDGE":
        _try_bridge("BRIDGE formation was requested")
        return

    if formation_preference == "COMPACT":
        _run_compact_preference(count)
        return

    # Strategy 1: FLEXIBLE
    var flexible_route: Array[Vector2i] = pathfinder.find_group_path(
        anchor_cell, _mission_goal_cell(), count, cohesion_radius, FLEXIBLE_MIN_OPEN)
    flexible_explored = pathfinder.explored_count
    if metrics != null:
        metrics.record_planning("FLEXIBLE", flexible_explored, pathfinder.path_found, flexible_route.size())
    if pathfinder.path_found:
        formation_mode = FormationMode.FLEXIBLE
        strategy_name = "FLEXIBLE"
        print("Swarm planner: FLEXIBLE route found, %d steps, %d cells explored." % [
            flexible_route.size(), flexible_explored])
        _begin_route(flexible_route)
        return

    if formation_preference == "FLEXIBLE":
        _fail(SwarmState.NO_PATH, "the requested FLEXIBLE formation has no route")
        return

    print("Swarm planner: no FLEXIBLE route (%d cells explored). Trying COMPACT." % flexible_explored)

    # Strategy 2: COMPACT. Can the Motes even gather around the current center?
    if not _navigation_space.cluster_fits(anchor_cell, count, _compact_plan_radius()):
        var no_fit := "no flexible route, and a compact group does not fit around %s" % anchor_cell
        if world.has_hazards():
            _try_bridge(no_fit)
        else:
            _fail(SwarmState.NO_PATH, no_fit)
        return

    var compact_route: Array[Vector2i] = pathfinder.find_group_path(
        anchor_cell, _mission_goal_cell(), count, _compact_plan_radius())
    compact_explored = pathfinder.explored_count
    if metrics != null:
        metrics.record_planning("COMPACT", compact_explored, pathfinder.path_found, compact_route.size())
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

func _run_compact_preference(count: int) -> void:
    if not _navigation_space.cluster_fits(anchor_cell, count, _compact_plan_radius()):
        _fail(SwarmState.NO_PATH, "the requested COMPACT formation does not fit around %s" % anchor_cell)
        return
    var compact_route: Array[Vector2i] = pathfinder.find_group_path(
        anchor_cell, _mission_goal_cell(), count, _compact_plan_radius())
    compact_explored = pathfinder.explored_count
    if metrics != null:
        metrics.record_planning("COMPACT", compact_explored, pathfinder.path_found, compact_route.size())
    if not pathfinder.path_found:
        _fail(SwarmState.NO_PATH, "the requested COMPACT formation has no route")
        return
    formation_mode = FormationMode.COMPACT
    strategy_name = "COMPACT"
    print("Swarm planner: requested COMPACT route found, %d steps, %d cells explored." % [
        compact_route.size(), compact_explored])
    _begin_route(compact_route)
    if state == SwarmState.NAVIGATING and not _is_compact(mote_cells, anchor_cell):
        reconfig_steps = 0
        _set_state(SwarmState.RECONFIGURING)
        print("Swarm planner: reconfiguring into the requested compact formation.")

# True if any Mote stands on a hazard cell.
func _any_mote_over_hazard() -> bool:
    for cell in mote_cells:
        if world.is_hazard(cell):
            return true
    return false

# Stores the chosen route and starts following it (or finishes at once if the
# center is already on the goal).
func _begin_route(chosen: Array[Vector2i]) -> void:
    route = chosen
    route_index = 0
    route_start = anchor_cell
    regroup_steps = 0
    settled = false
    if metrics != null:
        metrics.record_strategy(strategy_name)
        metrics.record_formation_change(_formation_name())

    if route.is_empty():
        _set_state(SwarmState.SUCCESS)
        if metrics != null:
            metrics.finish("SUCCESS", mission_time, motes.size())
        print("Swarm: GOAL REACHED, the center is already on the goal %s." % _mission_goal_cell())
    else:
        # Face the first step so the Motes trail behind the direction of travel.
        heading = route[0] - anchor_cell
        _set_state(SwarmState.NAVIGATING)
    queue_redraw()

func _clear_route() -> void:
    route.clear()
    route_index = 0

# ---------- Mission clock and dynamic obstacles ----------

# Starts a clean mission record (also used by R).
func _reset_mission(reset_reason := "RESET") -> void:
    if metrics != null:
        if mission_active:
            metrics.cancel("CANCELLED", mission_time, motes.size())
        metrics.reset_current()
    mission_active = false
    mission_time = 0.0
    mission_steps = 0
    replan_count = 0
    route_invalidated = false
    replacement_strategy = ""
    replan_log.clear()
    invalid_route.clear()
    invalid_cell = Vector2i(-1, -1)
    replan_time_left = 0.0
    if _overlay != null:
        _overlay.queue_redraw()
    _layout_dirty = false
    _changed_ids.clear()
    _replan_from_strategy = ""
    _replan_cause = ""
    _replan_sensed = {}
    _replan_focus = {}
    sensor_warnings = 0
    _sensor_alert = ""

# Asks for the test key (T) event. A real key press does the same. Tests and demos
# without a keyboard call this directly.
func press_test_key() -> void:
    _test_key_queued = true

# The cells the Motes stand on or are gliding into. A dynamic obstacle is never put
# on any of them.
func _occupied_cells() -> Array[Vector2i]:
    var cells: Array[Vector2i] = mote_cells.duplicate()
    if moving:
        for cell in pending_cells:
            if not cells.has(cell):
                cells.append(cell)
    return cells

# Runs once per physics frame, before the group moves: advances the mission clock and
# lets the world change its dynamic obstacles when a deterministic trigger is met.
func _update_mission_and_dynamics(delta: float) -> void:
    var key_down := Input.is_physical_key_pressed(KEY_T)
    if key_down and not _test_key_was_down:
        _test_key_queued = true
    _test_key_was_down = key_down

    if mission_active:
        mission_time += delta
    if not world.has_dynamic_obstacles():
        _test_key_queued = false
        return

    var context := {"mission_active": mission_active, "time": mission_time, "anchor": anchor_cell, "key": _test_key_queued}
    _test_key_queued = false
    world.evaluate_dynamics(context, _occupied_cells())

# A dynamic obstacle changed. The swarm only LOOKS at its route at the next cell
# boundary (see _choose_next_move), never in the middle of a glide.
func _on_dynamic_changed(ids: Array) -> void:
    _layout_dirty = true
    for id in ids:
        if not _changed_ids.has(id):
            _changed_ids.append(id)
    queue_redraw()

# ---------- Mote failure and recovery (Phase 13) ----------
# A Mote fails at a fixed, deterministic moment. Nothing is random. Two sources:
#   - a failure event of the scenario (a time on the mission clock, a waypoint, a region). Only the
#     "failure" scenario has them.
#   - the F key, in EVERY scenario: it fails the next active Mote (lowest id) during a mission (or
#     while driving by hand). With no mission running, F does nothing.
#
# What happens, in order:
#   1. The failure waits until every Mote is on a cell center (never mid-glide), and, when the
#      swarm is a bridge over a hazard, until failing that Mote leaves a valid anchored line
#      (see _failure_is_safe). A failure that has to wait shows FAILURE QUEUED.
#   2. The Mote leaves the ACTIVE lists, is dimmed and crossed out, and its cell becomes a
#      blocked cell. MOTE_FAILED shows it for FAILED_PAUSE seconds, the others stand still.
#   3. RECOVERING: recount the active Motes. If the center cell itself failed, pick a new
#      center. If the rest are no longer one connected group, close up with ordinary one-cell
#      steps. Then choose a strategy again with the Motes that are left (the same planner as
#      at the start of a mission), reconfiguring if that strategy needs it.
#   4. Continue to the goal, or end in NO_PATH or STALLED if nothing works.
# A bridge over a hazard keeps its line: a Mote only fails there when the rest still stand in a valid
# anchored line, and the recovery then resumes the crossing with the Motes that are left (or ends in
# NO_PATH, line kept, if there are too few). No Mote is ever left over a hazard without support.

# Records the F key. A real key press does the same. Tests without a keyboard call this.
func press_failure_key() -> void:
    _failure_key_queued = true

# Puts everything about failures back to "none" (R and a layout change do this): the failed Motes
# are removed from the scene and from the world, so a fresh full swarm can be created.
func _reset_failures() -> void:
    for mote in failed_motes:
        if is_instance_valid(mote):
            remove_child(mote)
            mote.queue_free()
    failed_motes.clear()
    world.clear_failed_motes()
    failure_log.clear()
    recovery_log.clear()
    failure_count = 0
    recovery_count = 0
    degraded = false
    _failure_fired = {}
    _failure_pending = {}
    _failure_key_queued = false
    _manual_failure_requests.clear()
    failure_waiting = false
    failure_deferred = 0
    _recovery_manual = false
    _recovery_finishing_bridge = false
    failed_time_left = 0.0
    recover_time_left = 0.0
    _recovery_steps = 0
    _recovery_from_strategy = ""
    _recovery_centered = false

# True if a failure (F or scheduled) is waiting for the swarm to stand on cell centers.
func _has_pending_failures() -> bool:
    return not _failure_pending.is_empty() or not _manual_failure_requests.is_empty()

# Failures only happen during a mission, or while the swarm is driven by hand. After a failure that
# happened in manual mode there is no mission, so the recovery states count as "by hand" too.
func _failure_allowed() -> bool:
    if motes.is_empty():
        return false
    if mission_active or state == SwarmState.MANUAL:
        return true
    return _recovery_manual and (state == SwarmState.MOTE_FAILED or state == SwarmState.RECOVERING)

# Looks at the F key and at the scenario's failure events once per frame, and marks what is due.
func _update_failure_triggers() -> void:
    var key_down := Input.is_physical_key_pressed(KEY_F)
    if key_down and not _failure_key_was_down:
        _failure_key_queued = true
    _failure_key_was_down = key_down

    # F works in every scenario. A press with no mission running (and not driving by hand) is dropped.
    if _failure_key_queued:
        _failure_key_queued = false
        if _failure_allowed():
            _manual_failure_requests.append(mission_time if mission_active else 0.0)

    var failures: Array = world.scenario_definition.get("failures", [])
    if failures.is_empty():
        return
    var context := {"mission_active": mission_active, "time": mission_time, "anchor": anchor_cell}
    for i in failures.size():
        var event: Dictionary = failures[i]
        if _failure_fired.has(i) and not Dynamics.repeats(event):
            continue
        if _failure_pending.has(i):
            continue
        if Dynamics.trigger_met(event["trigger"], context):
            _failure_pending[i] = mission_time

# True in the states that do not pass through _choose_next_move while the swarm stands still.
func _applies_failures_here() -> bool:
    return state == SwarmState.PLANNING or state == SwarmState.REPLANNING \
        or state == SwarmState.MOTE_FAILED or state == SwarmState.RECOVERING

# The safe-boundary rule. A failed Mote's body becomes a solid cell, so a failure must never leave a
# Mote hanging over a hazard with nothing holding it up:
#   - Nobody is over a hazard, and this Mote is on solid ground: always safe.
#   - The swarm is a bridge with Motes over the hazard: safe only if this Mote stands on solid
#     ground AND the Motes that stay form one straight, contiguous line along the bridge direction
#     that is still anchored on solid ground (World.bridge_line_valid). That means the Mote is an
#     END of the line. A Mote in the middle, or one over the hazard, has to wait.
# An unsafe failure is not dropped: it stays queued and is tried again at every cell boundary.
func _failure_is_safe(mote: Node2D) -> bool:
    var index := motes.find(mote)
    var cell: Vector2i = mote_cells[index]
    if not _any_mote_over_hazard() and not world.is_hazard(cell):
        return true
    if world.is_hazard(cell):
        return false
    var rest: Array[Vector2i] = mote_cells.duplicate()
    rest.remove_at(index)
    if rest.is_empty():
        return false
    var front := _line_front_of(rest, bridge_direction)
    return not front.is_empty() and _navigation_space.bridge_line_valid(front[0], bridge_direction, rest.size())

func _set_failure_waiting(value: bool) -> void:
    if value == failure_waiting:
        return
    failure_waiting = value
    if value:
        failure_deferred += 1
    _update_status()

# Applies every failure that is due, if the swarm is standing on cell centers and it is safe.
# Scheduled events go first (in order), then F presses, one Mote each. Returns true if a Mote
# failed (the swarm is then in MOTE_FAILED, or STALLED when none is left).
func _apply_pending_failures() -> bool:
    if not _failure_allowed():
        _failure_pending.clear()      # a failure only happens during a mission or by hand
        _manual_failure_requests.clear()
        _set_failure_waiting(false)
        return false
    if moving:
        return false
    var failures: Array = world.scenario_definition.get("failures", [])
    var applied := false
    var waiting := false
    var indexes := _failure_pending.keys()
    indexes.sort()
    for i in indexes:
        var event: Dictionary = failures[i]
        var mote := _pick_failing_mote(event["mote"])
        if mote != null and not _failure_is_safe(mote):
            waiting = true
            break
        var requested: float = _failure_pending[i]
        _failure_pending.erase(i)
        _failure_fired[i] = true
        if mote == null:
            continue
        _fail_mote(mote, event["trigger"], requested)
        applied = true
    while not waiting and not _manual_failure_requests.is_empty():
        var next_mote := _pick_failing_mote("next")
        if next_mote == null:
            _manual_failure_requests.clear()
            break
        if not _failure_is_safe(next_mote):
            waiting = true
            break
        var pressed: float = _manual_failure_requests.pop_front()
        _fail_mote(next_mote, {"type": "key", "key": "F"}, pressed)
        applied = true
    _set_failure_waiting(waiting)
    return applied

# Which Mote fails: the active Mote with the lowest id that is at least `wanted` (an id, or
# "next" for any), or the lowest active id if there is none. Deterministic, ids never change.
func _pick_failing_mote(wanted) -> Node2D:
    var minimum := -1
    if not (wanted is String):
        minimum = int(wanted)
    var best: Node2D = null
    var lowest: Node2D = null
    for mote in motes:
        if lowest == null or mote.mote_id < lowest.mote_id:
            lowest = mote
        if mote.mote_id >= minimum and (best == null or mote.mote_id < best.mote_id):
            best = mote
    return best if best != null else lowest

# One Mote stops working. See the header above.
func _fail_mote(mote: Node2D, trigger: Dictionary, requested_time := 0.0) -> void:
    var index := motes.find(mote)
    var cell: Vector2i = mote_cells[index]
    var entry := {
        "index": failure_count + 1,
        "mote_id": mote.mote_id,
        "cell": cell,
        # The mission clock (0.0 in manual mode, which has no clock) and the clock when the
        # failure was asked for. They differ when the failure had to wait for a safe boundary.
        "time": mission_time if mission_active else 0.0,
        "requested_time": requested_time,
        "during_mission": mission_active,
        "trigger": trigger,
        "active_before": motes.size(),
        "active_after": motes.size() - 1,
        "anchor": anchor_cell,
        "state_before": SwarmState.keys()[state],
        "strategy_before": strategy_name,
        "formation_before": FormationMode.keys()[formation_mode],
        "old_route_remaining": maxi(0, route.size() - route_index)}

    # It leaves the active lists (all of them are parallel to each other).
    motes.remove_at(index)
    mote_cells.remove_at(index)
    pending_cells = mote_cells.duplicate()
    # Remember how the swarm has to carry on afterwards (see _finish_recovery).
    if state == SwarmState.MANUAL:
        _recovery_manual = true
    if finishing_bridge:
        _recovery_finishing_bridge = true
    # A bridge plan was made for the full line: it is void.
    bridge_targets.clear()
    bridge_assignment.clear()
    finishing_bridge = false
    # A bridge plan that has not put anybody over the hazard yet is void: go back to a plain
    # formation. (With Motes over the hazard the bridge line stays, the safe-boundary rule has
    # made sure it is still a valid anchored line: see _recovery_step.)
    if formation_mode == FormationMode.BRIDGE and not _any_mote_over_hazard() and not world.is_hazard(cell):
        formation_mode = FormationMode.FLEXIBLE

    failed_motes.append(mote)
    mote.fail()
    world.add_failed_mote(cell, mote.mote_id)
    for other in motes:
        other.finish_move()
    moving = false
    _clear_route()
    reconfig_steps = 0
    regroup_steps = 0
    settled = true
    _layout_dirty = false

    failure_count += 1
    failure_log.append(entry)
    if metrics != null:
        metrics.record_failure(entry)
    degraded = true
    failed_time_left = FAILED_PAUSE
    status_note = "Mote %d lost at %s, %d of %d active" % [mote.mote_id, cell, motes.size(), motes.size() + failed_motes.size()]
    _set_state(SwarmState.MOTE_FAILED)
    print("Swarm: MOTE FAILED (%d) - Mote %d at %s during %s (%s), %d of %d Motes active." % [
        failure_count, mote.mote_id, cell, entry["state_before"], entry["formation_before"], motes.size(), motes.size() + failed_motes.size()])
    queue_redraw()
    if _overlay != null:
        _overlay.queue_redraw()

func _tick_mote_failed(delta: float) -> void:
    failed_time_left -= delta
    if failed_time_left <= 0.0:
        _begin_recovery()

func _begin_recovery() -> void:
    recover_time_left = RECOVER_PAUSE
    _recovery_steps = 0
    _recovery_centered = false
    _recovery_from_strategy = failure_log.back()["strategy_before"]
    _recovery_anchor_before = anchor_cell
    if metrics != null:
        metrics.record_event("Recovery started")
        if mission_active:
            metrics.record_replan("failure", _recovery_from_strategy, "", mission_time)
    status_note = "%d of %d Motes active" % [motes.size(), motes.size() + failed_motes.size()]
    _set_state(SwarmState.RECOVERING)
    print("Swarm: RECOVERING - %d of %d Motes active." % [motes.size(), motes.size() + failed_motes.size()])
    queue_redraw()

func _tick_recovering(delta: float) -> void:
    if recover_time_left > 0.0:
        recover_time_left -= delta
        return
    _recovery_step()

# One step of recovery, called when every Mote is on a cell center. Returns true if the Motes
# started to glide (closing up).
func _recovery_step() -> bool:
    var count := motes.size()
    if count < MIN_ACTIVE_MOTES:
        _recovery_fail(SwarmState.STALLED, "only %d active Mote%s left, a swarm needs at least %d to go on" % [count, "" if count == 1 else "s", MIN_ACTIVE_MOTES])
        return false
    # Motes over a hazard are held up by the bridge line. _failure_is_safe only lets a Mote fail when
    # the rest still stand in a valid anchored line, so the line is kept as it is: no re-centering and
    # no closing up (nobody may walk over a hazard). The planner then resumes the crossing from that
    # line, or ends in NO_PATH (line kept) if there are too few Motes for the gap that is left.
    if _any_mote_over_hazard():
        var front := _existing_line_front(bridge_direction)
        if front.is_empty() or not _navigation_space.bridge_line_valid(front[0], bridge_direction, count):
            _recovery_fail(SwarmState.STALLED, "the bridge line is no longer valid after the failure, so the Motes stay where they are")
            return false
        anchor_cell = front[0]
        pending_anchor = anchor_cell
        heading = bridge_direction
        return _finish_recovery()
    if world.is_hazard(failure_log.back()["cell"]):
        _recovery_fail(SwarmState.STALLED, "a Mote failed over the hazard: the line is broken and the Motes stay where they are")
        return false
    # A swarm that was leaving a bridge gathers around the goal in _finish_bridge, from wherever
    # the Motes stand, so there is nothing to re-center or close up here.
    if _recovery_finishing_bridge:
        return _finish_recovery()

    # 1. If the center cell itself is the failed Mote, or its body cut the group so that some
    #    Motes are now too far to WALK to the center, the group needs a new center.
    if not _recovery_centered:
        _recovery_centered = true
        if not _navigation_space.is_free(anchor_cell) or not _recovery_in_region():
            var center := _choose_recovery_center()
            if center == NO_RECOVERY_CENTER:
                _recovery_fail(SwarmState.STALLED, "the %d Motes that are left cannot regroup around a new center near %s" % [count, anchor_cell])
                return false
            anchor_cell = center
            pending_anchor = center

    # 2. If the rest are not one connected group around the center, close up.
    if not _recovery_settled():
        var arrangement := _best_arrangement(anchor_cell, heading, 0)
        _recovery_steps += 1
        if arrangement.is_empty() or arrangement == mote_cells or _recovery_steps > MAX_RECOVERY_STEPS + count:
            _recovery_fail(SwarmState.STALLED, "the %d Motes that are left could not close up into one connected group" % count)
            return false
        return _begin_step(anchor_cell, heading, arrangement)

    # 3. Plan again with the Motes that are left.
    return _finish_recovery()

const NO_RECOVERY_CENTER := Vector2i(-100000, -100000)

# True if every active Mote is inside the cohesion region of the center (reachable by walking
# within cohesion_radius steps, around the failed Mote).
func _recovery_in_region() -> bool:
    var near: Array[Vector2i] = _navigation_space.cells_near(anchor_cell, cohesion_radius)
    if near.is_empty():
        return false
    for cell in mote_cells:
        if not near.has(cell):
            return false
    return true

# True if the active Motes are one linked group, all inside the cohesion region of the center.
func _recovery_settled() -> bool:
    return _recovery_in_region() and _is_linked(mote_cells)

# The new center after a failure: a free cell within RECENTER_SEARCH_RADIUS of the old one that
# every remaining Mote can WALK to (around the failed Mote) and that has room for the swarm.
# It prefers the cell that is closest to all the Motes by walking: smallest longest walk, then
# smallest total walk, then nearest the old center, then a fixed order by row and column.
func _choose_recovery_center() -> Vector2i:
    var count := motes.size()
    var best := NO_RECOVERY_CENTER
    var best_key: Array = []
    var radius := RECENTER_SEARCH_RADIUS
    for dx in range(-radius, radius + 1):
        for dy in range(-radius, radius + 1):
            if abs(dx) + abs(dy) > radius:
                continue
            var candidate := anchor_cell + Vector2i(dx, dy)
            if not _navigation_space.is_free(candidate) or not _navigation_space.cluster_fits(candidate, count, cohesion_radius):
                continue
            var walk: Dictionary = _navigation_space.walking_distances(candidate, cohesion_radius + count)
            var reachable := true
            var farthest := 0
            var total := 0
            for cell in mote_cells:
                if not walk.has(cell):
                    reachable = false
                    break
                farthest = maxi(farthest, walk[cell])
                total += walk[cell]
            if not reachable:
                continue
            var key := [farthest, total, abs(dx) + abs(dy), candidate.y, candidate.x]
            if best_key.is_empty() or _key_less(key, best_key):
                best = candidate
                best_key = key
    return best

func _key_less(a: Array, b: Array) -> bool:
    for i in a.size():
        if a[i] != b[i]:
            return a[i] < b[i]
    return false

# The Motes are one group around a valid center: choose a strategy again, exactly as at the
# start of a mission, and carry on.
# Returns true if the Motes started to glide.
func _finish_recovery() -> bool:
    var entry := {
        "index": recovery_count + 1,
        "failure": failure_count,
        "mote_id": failure_log.back()["mote_id"],
        "active": motes.size(),
        "anchor_before": _recovery_anchor_before,
        "anchor_after": anchor_cell,
        "recovery_steps": _recovery_steps,
        "from_strategy": _recovery_from_strategy}
    flexible_explored = 0
    compact_explored = 0
    bridge_explored = 0
    status_note = ""

    # Driving by hand: there is no mission to plan, the swarm just stands still with the Motes
    # that are left and the user drives on.
    if _recovery_manual:
        _recovery_manual = false
        _recovery_finishing_bridge = false
        entry["outcome"] = "IDLE"
        entry["to_strategy"] = ""
        entry["new_route_length"] = 0
        entry["explored"] = [0, 0, 0]
        recovery_count += 1
        recovery_log.append(entry)
        if metrics != null:
            metrics.record_recovery(entry)
        settled = true
        _set_state(SwarmState.IDLE)
        print("Swarm: recovery %d finished by hand with %d Motes, IDLE." % [recovery_count, motes.size()])
        queue_redraw()
        return false

    # A swarm that was leaving the bridge line carries on with that (so GOAL REACHED is only shown
    # once the final formation has settled), any other swarm plans again.
    var leaving_bridge := _recovery_finishing_bridge
    _recovery_finishing_bridge = false
    if leaving_bridge:
        _finish_bridge()
    else:
        _run_planner()

    var found := state != SwarmState.NO_PATH and state != SwarmState.STALLED
    entry["outcome"] = SwarmState.keys()[state]
    entry["to_strategy"] = strategy_name if found else ""
    entry["new_route_length"] = route.size() if found else 0
    entry["explored"] = [flexible_explored, compact_explored, bridge_explored]
    if metrics != null:
        metrics.finish_replan(entry["to_strategy"])
    recovery_count += 1
    recovery_log.append(entry)
    if metrics != null:
        metrics.record_recovery(entry)
    print("Swarm: recovery %d finished: %s -> %s with %d Motes, %s." % [recovery_count, _recovery_from_strategy, entry["to_strategy"] if found else "no strategy", motes.size(), entry["outcome"]])
    queue_redraw()
    return moving

# Recovery is impossible: say why, keep the arrangement as it is.
func _recovery_fail(failure_state: SwarmState, reason: String) -> void:
    var entry := {
        "index": recovery_count + 1,
        "failure": failure_count,
        "mote_id": failure_log.back()["mote_id"],
        "active": motes.size(),
        "anchor_before": _recovery_anchor_before,
        "anchor_after": anchor_cell,
        "recovery_steps": _recovery_steps,
        "from_strategy": _recovery_from_strategy,
        "outcome": SwarmState.keys()[failure_state],
        "to_strategy": "",
        "new_route_length": 0,
        "explored": [0, 0, 0],
        "reason": reason}
    recovery_count += 1
    recovery_log.append(entry)
    if metrics != null:
        metrics.record_recovery(entry)
    _fail(failure_state, reason)

# ---------- Sensors ----------
# The sensors LOOK, they never move anything. Everything here either reads the grid through
# the sensor suite or decides whether to ask for a replan. See sensor_suite.gd for the model.

func _set_sensing_range(value: int) -> void:
    sensing_range = clampi(value, SensorSuite.MIN_RANGE, SensorSuite.MAX_RANGE)
    if sensor_suite != null:
        sensor_suite.sensing_range = sensing_range
        _refresh_sensor_reading()

func _set_sensor_diagonals(value: bool) -> void:
    sensor_diagonals = value
    if sensor_suite != null:
        sensor_suite.use_diagonals = value
        _refresh_sensor_reading()

# Shows or hides the sensor view (the V key does this). Display only.
func toggle_sensor_view() -> void:
    sensor_view = not sensor_view
    _refresh_sensor_reading()
    _update_sensor_label()
    if _overlay != null:
        _overlay.queue_redraw()

# The direction the swarm faces: the way it last moved or is going to move.
func _facing() -> Vector2i:
    if route_index < route.size():
        var toward := route[route_index] - anchor_cell
        if abs(toward.x) + abs(toward.y) == 1:
            return toward
    if abs(heading.x) + abs(heading.y) == 1:
        return heading
    return Vector2i.RIGHT

# The route centers still ahead, for the sensors to look at. A bridge route is a list
# of line FRONT cells, so each one stands for the cell the line's front moves onto.
func _route_ahead() -> Array[Vector2i]:
    var ahead: Array[Vector2i] = []
    if state != SwarmState.NAVIGATING and state != SwarmState.RECONFIGURING:
        return ahead
    if finishing_bridge:
        return ahead
    for i in range(route_index, mini(route.size(), route_index + sensing_range)):
        ahead.append(route[i])
    return ahead

# Takes a new reading from where the swarm stands now. With the sensors switched off
# there is no reading and the status says so.
func _refresh_sensor_reading() -> void:
    if not sensors_enabled or sensor_suite == null or motes.is_empty():
        sensor_reading = {}
        _set_sensor_status("SENSOR OFF")
        return
    sensor_reading = sensor_suite.scan(anchor_cell, _facing(), _route_ahead(), formation_mode == FormationMode.BRIDGE)
    if metrics != null:
        metrics.record_sensor_detection(sensor_reading)
    if sensor_view and _overlay != null:
        _overlay.queue_redraw()      # the rays follow the center
    var status: String = sensor_reading["status"]
    # While a sensor alert is being handled, keep saying what was found.
    if state == SwarmState.REPLANNING and _sensor_alert != "":
        status = _sensor_alert
    _set_sensor_status(status)

func _set_sensor_status(text: String) -> void:
    if text == sensor_status and sensor_label != null:
        _update_sensor_label()
        return
    sensor_status = text
    _update_sensor_label()
    if _overlay != null:
        _overlay.queue_redraw()

# True if the sensors find a route center within range that is not somewhere the swarm
# can go: a solid obstacle, the grid edge, or a hazard when the swarm is not a bridge.
# Only a swarm that is following a route is looked at. The sensors never override a route
# they find clear.
func _sensor_route_blocked() -> bool:
    if sensor_reading.is_empty() or sensor_reading["route"].is_empty():
        return false
    return sensor_reading["route"]["blocked"]

# The status to show while a replan was triggered by what was sensed.
func _alert_status() -> String:
    if sensor_reading.is_empty() or sensor_reading["route"].is_empty():
        return "OBSTACLE DETECTED"
    return "HAZARD DETECTED" if sensor_reading["route"]["type"] == "HAZARD" else "OBSTACLE DETECTED"

# A short record of what the sensors saw, for the replan log.
func _sensed_summary() -> Dictionary:
    if sensor_reading.is_empty():
        return {"enabled": false}
    var route: Dictionary = sensor_reading["route"]
    var forward: Dictionary = sensor_reading["rays"][0]
    return {
        "enabled": true,
        "center": sensor_reading["center"],
        "facing": sensor_reading["facing"],
        "route_blocked": not route.is_empty() and route["blocked"],
        "route_distance": route.get("distance", 0) if not route.is_empty() else 0,
        "route_cell": route.get("cell", Vector2i(-1, -1)) if not route.is_empty() else Vector2i(-1, -1),
        "route_type": route.get("type", "NONE") if not route.is_empty() else "NONE",
        "route_role": route.get("role", "") if not route.is_empty() else "",
        "forward_distance": forward["obstacle_distance"],
        "forward_type": forward["obstacle_type"],
        "status": sensor_reading["status"]}

func _update_sensor_label() -> void:
    if sensor_label == null:
        return
    sensor_label.visible = sensor_view
    if not sensor_view:
        return
    var text := "SENSOR  " + sensor_status.replace("SENSOR ", "")
    if sensor_status == "SENSOR OFF":
        text = "SENSOR OFF"
    elif not sensor_reading.is_empty():
        # Name what the status is about (the blocked route cell, or what is straight ahead),
        # so the distance shown always belongs to the word next to it.
        var focus: Dictionary = sensor_reading["focus"]
        if state == SwarmState.REPLANNING and _sensor_alert != "":
            focus = _replan_focus
        if not focus.is_empty():
            var what: String = focus["role"].replace("_", " ") if focus["role"] != "" and focus["role"] != "unknown" else focus["type"].to_lower()
            if focus["type"] == "DYNAMIC":
                what += " (dynamic)"
            if focus["source"] == "ROUTE":
                text += "   %s on route, %d ahead" % [what, focus["distance"]]
            else:
                text += "   %s %d %s" % [what, focus["distance"], focus["compass"]]
        text += "   range %d" % sensor_reading["range"]
    sensor_label.text = text
    var color := SENSOR_FREE_COLOR
    if sensor_status == "OBSTACLE DETECTED":
        color = SENSOR_SOLID_COLOR
    elif sensor_status == "HAZARD DETECTED":
        color = SENSOR_HAZARD_COLOR
    elif sensor_status == "SENSOR OFF":
        color = STATUS_COLOR
    sensor_label.add_theme_color_override("font_color", color)

# ---------- Replanning ----------

# True if the route the swarm is following no longer works. Only the centers still
# ahead are checked, with the same rule the planner used for the strategy in use.
# Only a swarm that is navigating (or gathering for) a planned route can be invalid.
func _plan_is_invalid() -> bool:
    if state != SwarmState.NAVIGATING and state != SwarmState.RECONFIGURING:
        return false
    if finishing_bridge or route.is_empty():
        return false
    invalid_cell = _first_invalid_center()
    return invalid_cell != Vector2i(-1, -1)

# The first center ahead on the route where the current strategy no longer fits, or
# (-1, -1) if the whole rest of the route still works.
func _first_invalid_center() -> Vector2i:
    var count := motes.size()
    for i in range(route_index, route.size()):
        var center := route[i]
        var fits := false
        match formation_mode:
            FormationMode.BRIDGE:
                fits = _navigation_space.bridge_line_valid(center, bridge_direction, count)
            FormationMode.COMPACT:
                fits = _navigation_space.cluster_fits(center, count, _compact_plan_radius())
            _:
                fits = _navigation_space.cluster_fits(center, count, cohesion_radius) and _navigation_space.free_cells_around(center) >= FLEXIBLE_MIN_OPEN
        if not fits:
            return center
    return Vector2i(-1, -1)

# The route is invalid: stop where we are (every Mote is on a cell center), keep the
# old route to show it, and plan again after a short pause so it can be read.
func _begin_replanning(cause: String = "signal") -> void:
    replan_count += 1
    _replan_cause = cause
    _replan_sensed = _sensed_summary()
    _replan_focus = sensor_reading["focus"].duplicate() if not sensor_reading.is_empty() else {}
    if cause == "sensor" or _replan_sensed.get("route_blocked", false):
        sensor_warnings += 1
        _sensor_alert = _alert_status()
    route_invalidated = true
    _replan_from_strategy = strategy_name
    if metrics != null:
        metrics.record_replan(cause, strategy_name, "", mission_time)
        if cause == "swarm_conflict":
            metrics.record_conflict_replan()
    invalid_route = route.slice(route_index)
    for mote in motes:
        mote.finish_move()
    _clear_route()
    reconfig_steps = 0
    regroup_steps = 0
    replan_time_left = REPLAN_PAUSE
    settled = true
    status_note = ("obstacle sensed at %s" % invalid_cell) if cause == "sensor" else ("route blocked at %s" % invalid_cell)
    _set_state(SwarmState.REPLANNING)
    _overlay.queue_redraw()
    print("Swarm: REPLANNING (%d) - the %s route is blocked at %s (found by: %s, changed: %s, sensed: %s)." % [
        replan_count, _replan_from_strategy, invalid_cell, cause, _changed_ids, _replan_sensed])
    queue_redraw()

func _tick_replanning(delta: float) -> void:
    replan_time_left -= delta
    if replan_time_left <= 0.0:
        _run_replanner()

# Chooses a strategy again, exactly as at the start of a mission: FLEXIBLE, then
# COMPACT, then BRIDGE when the world has hazards, else NO_PATH. It plans from where
# the swarm stands now.
func _run_replanner() -> void:
    var entry := {
        "index": replan_count,
        "time": mission_time,
        "changed": _changed_ids.duplicate(),
        "blocked_at": invalid_cell,
        "from_strategy": _replan_from_strategy,
        "old_route_remaining": invalid_route.size(),
        "cause": _replan_cause,
        "sensed": _replan_sensed.duplicate()}
    _changed_ids.clear()
    flexible_explored = 0
    compact_explored = 0
    bridge_explored = 0
    invalid_route = []
    invalid_cell = Vector2i(-1, -1)
    status_note = ""
    _overlay.queue_redraw()

    _run_planner()

    var found := state != SwarmState.NO_PATH and state != SwarmState.STALLED
    entry["outcome"] = SwarmState.keys()[state]
    entry["to_strategy"] = strategy_name if found else ""
    entry["new_route_length"] = route.size() if found else 0
    entry["explored"] = [flexible_explored, compact_explored, bridge_explored]
    replacement_strategy = entry["to_strategy"]
    if metrics != null:
        metrics.finish_replan(entry["to_strategy"])
    replan_log.append(entry)
    print("Swarm: replan %d finished: %s -> %s, %s." % [replan_count, _replan_from_strategy, replacement_strategy if found else "no strategy", entry["outcome"]])
    queue_redraw()

# ---------- Reconfiguring ----------

# One step of gathering into the COMPACT formation, the BRIDGE line, or (after a
# bridge crossing) the final FLEXIBLE or COMPACT formation, using ordinary
# one-cell Mote steps (staggered glides, unique cells, never blocked, hazard or out
# of bounds). Moving is free here, so lagging Motes always close up; it ends when
# no step improves the arrangement. Then the swarm checks that the formation
# really exists.
func _reconfigure_step() -> bool:
    var is_bridge := formation_mode == FormationMode.BRIDGE
    var formation_name := "bridge"
    if not is_bridge:
        formation_name = "compact" if formation_mode == FormationMode.COMPACT else "flexible"

    var arrangement := _best_arrangement(anchor_cell, heading, 0)
    if not arrangement.is_empty() and arrangement != mote_cells:
        reconfig_steps += 1
        if reconfig_steps > _reconfig_limit():
            _fail(SwarmState.STALLED, "reconfiguration into a %s formation did not finish" % formation_name)
            return false
        return _begin_step(anchor_cell, heading, arrangement)

    var ready := false
    if is_bridge:
        ready = _is_bridge_formed()
    elif formation_mode == FormationMode.COMPACT:
        ready = _is_compact(mote_cells, anchor_cell)
    else:
        ready = _is_flexible_formed()

    if not ready:
        _fail(SwarmState.STALLED, "the Motes could not gather into a %s formation" % formation_name)
        return false

    if finishing_bridge:
        # The final formation around the goal has settled: the mission is done.
        finishing_bridge = false
        _set_state(SwarmState.SUCCESS)
        if metrics != null:
            metrics.finish("SUCCESS", mission_time, motes.size())
        print("Swarm: GOAL REACHED, final %s formation around %s, Motes at %s." % [formation_name.to_upper(), anchor_cell, mote_cells])
        return false

    if is_bridge:
        anchor_cell = bridge_front    # the line's front cell is now the center
    _set_state(SwarmState.NAVIGATING)
    print("Swarm planner: %s formation ready. Navigating." % formation_name)
    return _choose_next_move()

# True if the Motes make a valid FLEXIBLE group around the center: every Mote on
# free ground inside the cohesion radius, and connected.
func _is_flexible_formed() -> bool:
    var near: Array[Vector2i] = _navigation_space.cells_near(anchor_cell, cohesion_radius)
    for cell in mote_cells:
        if not near.has(cell):
            return false
    return _is_linked(mote_cells)

# True if every Mote is within the compact radius of the center (and so the
# group is one tight cluster).
func _is_compact(cells: Array[Vector2i], center: Vector2i) -> bool:
    var near: Array[Vector2i] = _navigation_space.cells_near(center, _compact_radius_at(center))
    for cell in cells:
        if not near.has(cell):
            return false
    return _is_linked(cells)

# The largest radius a COMPACT swarm may need: a straight line of N Motes reaches
# N / 2 steps from its middle, so a compact swarm can pass a 1-wide corridor.
# For 3 Motes this is 1.
func _compact_plan_radius() -> int:
    return max(COMPACT_RADIUS, motes.size() / 2)

# How tight "compact" is at this center: the smallest radius whose free cells can
# hold the whole swarm (more room around the center = a tighter cluster), never
# more than the planning radius. On open ground 3 to 5 Motes need radius 1 and
# 6 to 8 Motes radius 2. In a 1-wide corridor it is the length of the line.
func _compact_radius_at(center: Vector2i) -> int:
    var limit := _compact_plan_radius()
    for r in range(COMPACT_RADIUS, limit + 1):
        if _navigation_space.cells_near(center, r).size() >= motes.size():
            return r
    return limit

# ---------- Strategy 3: BRIDGE ----------

# Tries to cross a hazard strip with a straight line of Motes. Only called when
# the world has hazards and FLEXIBLE and COMPACT both failed (`earlier_reasons`
# says why). Either starts the bridge (RECONFIGURING or NAVIGATING) or fails with
# a clear reason: no room for the line, not enough Motes, or no bridge route.
func _try_bridge(earlier_reasons: String) -> void:
    var count := motes.size()
    var direction := _bridge_direction()
    var total_explored := 0

    var fronts := _bridge_start_fronts(direction, count)
    if fronts.is_empty():
        if metrics != null:
            metrics.record_planning("BRIDGE", 0, false, 0)
        _fail(SwarmState.NO_PATH, "%s, and there is no room for a bridge line near %s" % [earlier_reasons, anchor_cell])
        return

    # The start line needing the least movement that has a route wins.
    for front in fronts:
        var bridge_route: Array[Vector2i] = pathfinder.find_bridge_path(front, _mission_goal_cell(), direction, count)
        bridge_explored = pathfinder.explored_count
        total_explored += bridge_explored
        if pathfinder.path_found:
            # After crossing, the whole line must be back on solid ground so that it
            # can leave the straight line. If the ground beyond the hazard is too
            # short for the line, refuse now, before anything moves.
            var final_front := bridge_route[-1] if not bridge_route.is_empty() else front
            if not _line_all_ground(final_front, direction, count):
                if metrics != null:
                    metrics.record_planning("BRIDGE", total_explored, true, bridge_route.size())
                _fail(SwarmState.NO_PATH, "%s, and a bridge line of %d Motes cannot end completely on solid ground beyond the hazard (not enough room)" % [earlier_reasons, count])
                return
            if metrics != null:
                metrics.record_planning("BRIDGE", total_explored, true, bridge_route.size())
            _start_bridging(front, direction, bridge_route)
            return

    var needed := _min_motes_for_bridge(direction)
    if needed > 0:
        if metrics != null:
            metrics.record_planning("BRIDGE", total_explored, false, 0)
        _fail(SwarmState.NO_PATH, "%s, and a bridge needs at least %d Motes (have %d)" % [earlier_reasons, needed, count])
    else:
        if metrics != null:
            metrics.record_planning("BRIDGE", total_explored, false, 0)
        _fail(SwarmState.NO_PATH, "%s, and no bridge route exists" % earlier_reasons)

# The line points along the dominant axis from the center toward the goal.
func _bridge_direction() -> Vector2i:
    var delta: Vector2i = _mission_goal_cell() - anchor_cell
    if abs(delta.x) >= abs(delta.y):
        return Vector2i.RIGHT if delta.x >= 0 else Vector2i.LEFT
    return Vector2i.DOWN if delta.y >= 0 else Vector2i.UP

# Start lines the swarm could form, best first: lines whose cells are all on
# solid ground within BRIDGE_START_SEARCH_RADIUS of the center (cheapest total
# Mote movement first, ties in a fixed order), plus the line the Motes already
# stand in, for example after stopping on a bridge.
func _bridge_start_fronts(direction: Vector2i, count: int) -> Array[Vector2i]:
    var scored: Array = []
    var candidates: Array[Vector2i] = _navigation_space.cells_near(anchor_cell, BRIDGE_START_SEARCH_RADIUS)

    var existing := _existing_line_front(direction)
    if not existing.is_empty() and not candidates.has(existing[0]):
        candidates.append(existing[0])

    for order in candidates.size():
        var front := candidates[order]
        if not _navigation_space.bridge_line_valid(front, direction, count):
            continue
        var cells: Array[Vector2i] = _navigation_space.bridge_line_cells(front, direction, count)
        var all_ground := true
        for cell in cells:
            if not _navigation_space.is_free(cell):
                all_ground = false
        var already_formed := _same_cells(cells, mote_cells)
        if not all_ground and not already_formed:
            continue    # the Motes cannot walk onto hazard cells to form it
        var assignment := _assign_to_line(mote_cells, cells, direction)
        var travel := 0
        for k in assignment.size():
            travel += (mote_cells[k] - assignment[k]).length_squared()
        scored.append([travel, order, front])

    scored.sort_custom(func(a: Array, b: Array) -> bool:
        return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))

    var fronts: Array[Vector2i] = []
    for entry in scored:
        fronts.append(entry[2])
    return fronts

# If the Motes already stand in one straight, contiguous line along `direction`,
# returns [its front cell], otherwise [].
func _existing_line_front(direction: Vector2i) -> Array[Vector2i]:
    return _line_front_of(mote_cells, direction)

# The same for any list of cells: [front cell] if they form one straight, contiguous line along
# `direction`, otherwise [].
func _line_front_of(cells: Array[Vector2i], direction: Vector2i) -> Array[Vector2i]:
    var result: Array[Vector2i] = []
    var ordered: Array[Vector2i] = cells.duplicate()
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
        for front in _navigation_space.cells_near(anchor_cell, BRIDGE_START_SEARCH_RADIUS):
            var all_ground := true
            var line: Array[Vector2i] = _navigation_space.bridge_line_cells(front, direction, n)
            for cell in line:
                if not _navigation_space.is_free(cell):
                    all_ground = false
            if not all_ground:
                continue
            pathfinder.find_bridge_path(front, _mission_goal_cell(), direction, n)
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
    var line_cells: Array[Vector2i] = _navigation_space.bridge_line_cells(front, direction, motes.size())
    bridge_targets = line_cells
    bridge_assignment = _assign_to_line(mote_cells, line_cells, direction)
    if metrics != null:
        metrics.record_strategy("BRIDGE")
        metrics.record_formation_change("BRIDGE")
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

# Which line cell each Mote heads for. Motes and line cells are both put in order
# along the line's direction (ties: sideways position, then Mote order) and paired
# in that order. That keeps the paths from crossing and is cheap for any swarm size.
func _assign_to_line(cells: Array[Vector2i], targets: Array[Vector2i], direction: Vector2i) -> Array[Vector2i]:
    var sideways := Vector2i(-direction.y, direction.x)
    var order: Array[int] = []
    for i in cells.size():
        order.append(i)
    order.sort_custom(func(a: int, b: int) -> bool:
        var pa := cells[a].x * direction.x + cells[a].y * direction.y
        var pb := cells[b].x * direction.x + cells[b].y * direction.y
        if pa != pb:
            return pa < pb
        var sa := cells[a].x * sideways.x + cells[a].y * sideways.y
        var sb := cells[b].x * sideways.x + cells[b].y * sideways.y
        if sa != sb:
            return sa < sb
        return a < b)

    var sorted_targets: Array[Vector2i] = targets.duplicate()
    sorted_targets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
        return a.x * direction.x + a.y * direction.y < b.x * direction.x + b.y * direction.y)

    var assignment: Array[Vector2i] = []
    assignment.resize(cells.size())
    for k in order.size():
        assignment[order[k]] = sorted_targets[k]
    return assignment

# The bridge line has reached the end of its route. It must stay a straight line
# while ANY Mote is over the hazard, but it is not the final formation. Once every
# Mote is back on solid ground the swarm leaves the line, visibly and one cell at a
# time (no teleporting):
#   1. FLEXIBLE if a flexible group fits around the goal (the same rule the planner
#      uses for FLEXIBLE routes),
#   2. otherwise COMPACT if a compact group fits there,
#   3. otherwise STALLED: nothing is forced, and the bridge line is kept as it is.
# GOAL REACHED is shown only after the final formation has settled.
func _finish_bridge() -> bool:
    for cell in mote_cells:
        if not _navigation_space.is_free(cell):
            _fail(SwarmState.STALLED, "the bridge line is still over the hazard, so it cannot leave the line")
            return false

    var goal: Vector2i = _mission_goal_cell()
    var count := motes.size()
    var final_mode: FormationMode
    if _navigation_space.cluster_fits(goal, count, cohesion_radius) and _navigation_space.free_cells_around(goal) >= FLEXIBLE_MIN_OPEN:
        final_mode = FormationMode.FLEXIBLE
    elif _navigation_space.cluster_fits(goal, count, _compact_plan_radius()):
        final_mode = FormationMode.COMPACT
    else:
        _fail(SwarmState.STALLED, "no flexible or compact formation of %d Motes fits around the goal %s, so the bridge line is kept" % [count, goal])
        return false

    formation_mode = final_mode
    bridge_targets.clear()
    bridge_assignment.clear()
    anchor_cell = goal
    pending_anchor = goal
    heading = bridge_direction
    reconfig_steps = 0
    settled = false
    finishing_bridge = true
    _set_state(SwarmState.RECONFIGURING)
    print("Swarm planner: the bridge line is back on solid ground. Reconfiguring into a %s formation around the goal." % (
        "FLEXIBLE" if final_mode == FormationMode.FLEXIBLE else "COMPACT"))
    queue_redraw()
    return _reconfigure_step()

# True if every cell of the straight line (front cell, direction, count) is solid
# ground, none of it over the hazard.
func _line_all_ground(front: Vector2i, direction: Vector2i, count: int) -> bool:
    var cells: Array[Vector2i] = _navigation_space.bridge_line_cells(front, direction, count)
    for cell in cells:
        if not _navigation_space.is_free(cell):
            return false
    return true

func _is_bridge_formed() -> bool:
    return _same_cells(bridge_targets, mote_cells)

# One whole-line step in `step`: every Mote moves one cell the same way. Legal
# only if the Motes stand exactly in the line behind the current front and the
# shifted line is still valid (World.bridge_line_valid). Returns the new cells,
# or an empty array if the step is not allowed.
func _bridge_shift(step: Vector2i) -> Array[Vector2i]:
    var result: Array[Vector2i] = []
    var count := motes.size()
    var current_line: Array[Vector2i] = _navigation_space.bridge_line_cells(anchor_cell, bridge_direction, count)
    if not _same_cells(current_line, mote_cells):
        return result
    if not _navigation_space.bridge_line_valid(anchor_cell + step, bridge_direction, count):
        return result
    for cell in mote_cells:
        result.append(cell + step)
    return result

# ---------- Formation mode rules ----------

# The cohesion radius that is a HARD rule right now. COMPACT travel keeps every
# Mote within one step more than the planning radius (tighter than FLEXIBLE).
# While RECONFIGURING the wider flexible radius applies, so Motes that are
# farther away can step inward. A BRIDGE line can be long, so while gathering
# into it the region grows with the number of Motes.
func _hard_radius() -> int:
    if formation_mode == FormationMode.BRIDGE:
        return cohesion_radius + BRIDGE_START_SEARCH_RADIUS + motes.size()
    if formation_mode == FormationMode.COMPACT and state != SwarmState.RECONFIGURING and state != SwarmState.RECOVERING:
        return _compact_plan_radius() + 1
    return cohesion_radius

# Limits that grow a little with the swarm size: more Motes need more steps to
# close up or to gather into a formation.
func _regroup_limit() -> int:
    return MAX_REGROUP_STEPS + 2 * max(0, motes.size() - 3)

func _reconfig_limit() -> int:
    return MAX_RECONFIG_STEPS + 2 * max(0, motes.size() - 3)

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

    # A BRIDGE line that shifts sideways (across its own direction) moves all at
    # once, so it stays one straight line on screen the whole time, also while it
    # is over the hazard. Moving along its own direction keeps the stagger: the
    # Motes then stay on one row.
    if formation_mode == FormationMode.BRIDGE and state != SwarmState.RECONFIGURING \
            and new_heading != bridge_direction and new_heading != -bridge_direction:
        return delays

    movers.sort_custom(func(a: int, b: int) -> bool:
        var forward_a := new_cells[a].x * new_heading.x + new_cells[a].y * new_heading.y
        var forward_b := new_cells[b].x * new_heading.x + new_cells[b].y * new_heading.y
        if forward_a != forward_b:
            return forward_a > forward_b
        return a < b)

    # The whole stagger of a step is capped, so a big swarm stays quick.
    var per_rank := stagger_delay
    if movers.size() > 1:
        per_rank = min(stagger_delay, MAX_STAGGER_TOTAL / float(movers.size() - 1))
    for rank in movers.size():
        delays[movers[rank]] = rank * per_rank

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
func _best_arrangement(center: Vector2i, step_heading: Vector2i, move_cost: int = MOVE_COST, must_move: bool = false, score_center: Vector2i = NO_SCORE_CENTER) -> Array[Vector2i]:
    var result: Array[Vector2i] = []
    coordination_blocked_last = false
    var context := _scoring_context(center, step_heading, move_cost, must_move, score_center)
    if context.is_empty():
        return result
    var region: Dictionary = context["region"]
    var catch_up: Dictionary = context.get("catch_up", {})

    # What each Mote may do: stay or step, as long as it ends up in the region.
    # Only after a bridge crossing, a Mote that is still OUTSIDE the region (the
    # tail of a long line can end up farther from the goal than the region
    # reaches) may also step to a free cell closer to the center, so it can walk in.
    var options: Array = []
    for i in motes.size():
        var cell_options: Array[Vector2i] = []
        var outside := not catch_up.is_empty() and not region.has(mote_cells[i])
        for step in MOTE_STEPS:
            var cell := mote_cells[i] + step
            if region.has(cell):
                cell_options.append(cell)
            elif outside and catch_up.has(cell) and _is_closer(context, cell, mote_cells[i], center):
                cell_options.append(cell)
        if cell_options.is_empty():
            return result    # this Mote cannot get anywhere near the center
        options.append(cell_options)

    # Few Motes: try every combination (exact). More Motes: the scalable method.
    if motes.size() > exact_search_max:
        return _scalable_arrangement(options, context)

    var best := {"score": 1 << 30, "movers": 1 << 30, "cells": result}
    var chosen: Array[Vector2i] = []
    _search_arrangements(0, options, chosen, context, best)

    result.assign(best["cells"])
    return result

# True if `cell` is closer to the center than `current` is: by walking distance when there is a
# walking map (recovering), by straight grid distance otherwise (after a bridge crossing).
func _is_closer(context: Dictionary, cell: Vector2i, current: Vector2i, center: Vector2i) -> bool:
    var walk: Dictionary = context.get("walk", {})
    if walk.is_empty():
        return _cell_gap(cell, center) < _cell_gap(current, center)
    return walk.get(cell, 1 << 20) < walk.get(current, 1 << 20)

# Everything the score needs: the allowed cells around `center` (with their wall
# contacts), the formation mode's settings, and the cost of moving. The hard rules
# (the cohesion region) belong to `center`. The score can aim at a different cell,
# `score_center`: used to catch up toward where the swarm wants to go while
# staying legal around where it is. Returns an empty dictionary if the swarm
# does not fit around `center` at all.
func _scoring_context(center: Vector2i, step_heading: Vector2i, move_cost: int, must_move: bool, score_center: Vector2i = NO_SCORE_CENTER) -> Dictionary:
    if score_center == NO_SCORE_CENTER:
        score_center = center
    var radius := _hard_radius()
    if not _navigation_space.cluster_fits(center, motes.size(), radius):
        coordination_blocked_last = world.cluster_fits(center, motes.size(), radius)
        return {}

    # The cells the swarm may use, each with its number of wall contacts.
    var region := {}
    for cell in _navigation_space.cells_near(center, radius):
        region[cell] = _wall_contacts(cell)

    # COMPACT mode: the cells that count as "compact" at this center.
    var compact_zone := {}
    if formation_mode == FormationMode.COMPACT:
        for cell in _navigation_space.cells_near(score_center, _compact_radius_at(score_center)):
            compact_zone[cell] = true

    # Catch-up cells (see _best_arrangement): free cells just beyond the region.
    # Only while the swarm gathers into its final formation after a bridge.
    var catch_up := {}
    var walk := {}
    if finishing_bridge:
        for cell in _navigation_space.cells_near(center, radius + motes.size()):
            if not region.has(cell):
                catch_up[cell] = _wall_contacts(cell)
    elif state == SwarmState.RECOVERING:
        # After a failure the failed Mote's body can cut the group in two, and the Motes on the
        # far side have to WALK AROUND it. So while recovering, distance to the center is the
        # walking distance (around obstacles), and a Mote outside the region may step to any free
        # cell that is closer to the center by walking.
        walk = _navigation_space.walking_distances(center, radius + motes.size())
        for cell in walk:
            if not region.has(cell):
                catch_up[cell] = _wall_contacts(cell)
    var context := {"center": score_center, "heading": step_heading, "region": region, "catch_up": catch_up, "walk": walk,
        # A group that is already split cannot become linked in one step, so while it is split the
        # recovery may take steps that leave it unlinked. Once it is linked, it must stay linked.
        "allow_unlinked": state == SwarmState.RECOVERING and not _is_linked(mote_cells),
        "move_cost": move_cost, "must_move": must_move, "ideal_gap": _ideal_gap(),
        "compact_zone": compact_zone,
        "one_sided_spacing": formation_mode == FormationMode.COMPACT and motes.size() > SPACING_TWO_SIDED_MAX}

    # BRIDGE: while gathering, the only goal is to stand on the line's cells.
    if formation_mode == FormationMode.BRIDGE:
        context["bridge_targets"] = bridge_targets
        context["bridge_assignment"] = bridge_assignment
    return context

# The score of an arrangement (lower is better) as the arrangement search sees it,
# or -1 if the arrangement is not legal there. Used to compare search methods.
func arrangement_score(cells: Array[Vector2i], center: Vector2i, step_heading: Vector2i, move_cost: int = MOVE_COST, must_move: bool = false) -> int:
    var context := _scoring_context(center, step_heading, move_cost, must_move)
    if context.is_empty() or cells.size() != motes.size():
        return -1
    var region: Dictionary = context["region"]
    var seen := {}
    for i in cells.size():
        if not region.has(cells[i]) or seen.has(cells[i]):
            return -1
        if (cells[i] - mote_cells[i]).length_squared() > 1:
            return -1
        seen[cells[i]] = true
    if not _is_legal(cells, context):
        return -1
    return _total_score(cells, context)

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
    if not _is_legal(cells, context):
        return

    var movers := _count_movers(cells)
    var score := _total_score(cells, context)

    # Strictly better score wins; at an equal score fewer movers wins; otherwise
    # the combination found first is kept (the search order is fixed).
    if score < best["score"] or (score == best["score"] and movers < best["movers"]):
        best["score"] = score
        best["movers"] = movers
        best["cells"] = cells.duplicate()

# An arrangement is LEGAL if no two Motes exchange cells (they would glide
# through each other), the Motes stay linked as one group, and, when the center
# is advancing, at least one Mote actually moves. Uniqueness, the region and
# one-step moves are guaranteed by how the candidates are built.
func _is_legal(cells: Array[Vector2i], context: Dictionary) -> bool:
    for i in cells.size():
        for j in range(i + 1, cells.size()):
            if cells[i] == mote_cells[j] and cells[j] == mote_cells[i] and cells[i] != mote_cells[i]:
                return false
    if not _is_linked(cells) and not context.get("allow_unlinked", false):
        return false
    if context["must_move"] and _count_movers(cells) == 0:
        return false
    return true

func _count_movers(cells: Array[Vector2i]) -> int:
    var movers := 0
    for i in cells.size():
        if cells[i] != mote_cells[i]:
            movers += 1
    return movers

# The score used to compare arrangements: how good it is, plus the cost of moving.
func _total_score(cells: Array[Vector2i], context: Dictionary) -> int:
    return _arrangement_cost(cells, context) + int(context["move_cost"]) * _count_movers(cells)

func _arrangement_cost(cells: Array[Vector2i], context: Dictionary) -> int:
    var cost := 0
    for i in cells.size():
        cost += _cell_cost(i, cells[i], context)

    # Gathering into a bridge line: only how far each Mote is from its line cell.
    if context.has("bridge_targets"):
        return cost

    for i in cells.size():
        for j in range(i + 1, cells.size()):
            cost += _pair_cost(cells[i], cells[j], context)

    if not cells.has(context["center"]):
        cost += LEADER_WEIGHT

    return cost

# The part of the score that belongs to ONE Mote standing on `cell`.
func _cell_cost(index: int, cell: Vector2i, context: Dictionary) -> int:
    # Gathering into a bridge line: squared distance to this Mote's line cell
    # (0 means the line is formed).
    if context.has("bridge_targets"):
        return (cell - context["bridge_assignment"][index]).length_squared()

    var center: Vector2i = context["center"]
    var step_heading: Vector2i = context["heading"]
    var region: Dictionary = context["region"]
    var compact_zone: Dictionary = context.get("compact_zone", {})
    var offset := cell - center
    var cost := CENTER_WEIGHT * offset.length_squared()
    var walk: Dictionary = context.get("walk", {})
    if not walk.is_empty():
        # recovering: how far it is to WALK to the center, around the failed Mote
        var steps: int = walk.get(cell, 100)
        cost = CENTER_WEIGHT * steps * steps
    if not compact_zone.is_empty() and not compact_zone.has(cell):
        cost += COMPACT_PULL
    cost += AHEAD_WEIGHT * max(0, offset.x * step_heading.x + offset.y * step_heading.y)
    var contacts: int = region[cell] if region.has(cell) else context["catch_up"][cell]
    cost += WALL_WEIGHT * contacts
    return cost

# The part of the score that belongs to a PAIR of Motes: how far their gap is
# from the mode's comfortable gap.
func _pair_cost(a: Vector2i, b: Vector2i, context: Dictionary) -> int:
    var gap := _cell_gap(a, b) - int(context["ideal_gap"])
    if gap > 0 and context["one_sided_spacing"]:
        return 0
    return SPACING_WEIGHT * gap * gap

# ---------- Scalable assignment ----------
#
# For more Motes than `exact_search_max`, trying every combination is too slow
# (5 choices per Mote: 3,125 combinations for 5 Motes, 390,625 for 8). This
# method uses the SAME score and the SAME legal-arrangement rules, but searches
# only the most promising part of the space:
#   1. Beam search. The Motes are handled in fixed order. After each Mote, only
#      the BEAM_WIDTH cheapest partial arrangements are kept (cost so far plus
#      the cheapest each remaining Mote could still cost). Keeping many partial
#      arrangements, not just one, is what lets whole chains of Motes shift
#      together, which a one-Mote-at-a-time method cannot do. Width 1 would be
#      plain greedy.
#   2. Polish. The best legal result is then improved, as long as the score gets
#      lower (at most POLISH_PASSES sweeps), by moving one Mote, by moving one
#      Mote into a cell whose occupant moves away, or by a "push chain": a Mote
#      steps into a cell, the Mote standing there is pushed one step the same
#      way, and so on down the line. Push chains are how a whole queue of Motes
#      shuffles forward together, for example through a narrow corridor.
# Everything is in a fixed order, so the same situation gives the same answer.
#
# The trade-off: the exact search is always optimal but grows with 5^N. This one
# costs about N * BEAM_WIDTH * 5 steps, but it can miss the best arrangement when
# the beam is too narrow. It is compared with the exact search in the tests.
# Short and simple on purpose: no optimization libraries.
func _scalable_arrangement(options: Array, context: Dictionary) -> Array[Vector2i]:
    var result: Array[Vector2i] = []
    var count := options.size()
    var bridge_gathering := context.has("bridge_targets")

    # What each Mote costs at the very least, to rank partial arrangements fairly.
    var cheapest_rest: Array[int] = []
    cheapest_rest.resize(count + 1)
    cheapest_rest[count] = 0
    for i in range(count - 1, -1, -1):
        var cheapest := 1 << 30
        for cell in options[i]:
            cheapest = min(cheapest, _single_cost(i, cell, context))
        cheapest_rest[i] = cheapest_rest[i + 1] + cheapest

    # 1. Beam search. A partial arrangement is [rank key, serial, cost so far, cells].
    var beam: Array = [[0, 0, 0, [] as Array[Vector2i]]]
    var serial := 0
    for i in count:
        var expanded: Array = []
        for partial in beam:
            var placed: Array[Vector2i] = partial[3]
            for cell in options[i]:
                if placed.has(cell):
                    continue
                var cost: int = partial[2] + _single_cost(i, cell, context)
                if not bridge_gathering:
                    for other in placed:
                        cost += _pair_cost(other, cell, context)
                var extended := placed.duplicate()
                extended.append(cell)
                serial += 1
                expanded.append([cost + cheapest_rest[i + 1], serial, cost, extended])
        if expanded.is_empty():
            return result
        expanded.sort_custom(func(a: Array, b: Array) -> bool:
            return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
        beam = expanded.slice(0, BEAM_WIDTH)

        # If the center is advancing, some Mote must move. Moving costs a little,
        # so make sure arrangements with a mover are not all cut from the beam.
        if context["must_move"] and i < count - 1:
            var has_mover := false
            for partial in beam:
                if _count_movers_prefix(partial[3]) > 0:
                    has_mover = true
                    break
            if not has_mover:
                for partial in expanded:
                    if _count_movers_prefix(partial[3]) > 0:
                        beam.append(partial)
                        if beam.size() >= BEAM_WIDTH + BEAM_WIDTH / 4:
                            break

    # Pick the best LEGAL complete arrangement (the leader term, links and swaps
    # can only be judged now).
    var best_cells: Array[Vector2i] = []
    var best_score := 1 << 30
    var best_movers := 1 << 30
    for partial in beam:
        var cells: Array[Vector2i] = partial[3]
        if not _is_legal(cells, context):
            continue
        var score := _total_score(cells, context)
        var movers := _count_movers(cells)
        if score < best_score or (score == best_score and movers < best_movers):
            best_cells = cells
            best_score = score
            best_movers = movers

    # "Everybody stays" is also a candidate (when it is legal and allowed).
    var stay := mote_cells.duplicate()
    if _cells_in_options(stay, options) and _is_legal(stay, context):
        var stay_score := _total_score(stay, context)
        if best_cells.is_empty() or stay_score < best_score:
            best_cells = stay

    if best_cells.is_empty():
        return result

    # 2. Polish.
    return _polish(best_cells, options, context)

# The cost of ONE Mote standing on `cell`, including the cost of moving there.
func _single_cost(index: int, cell: Vector2i, context: Dictionary) -> int:
    var cost := _cell_cost(index, cell, context)
    if cell != mote_cells[index]:
        cost += int(context["move_cost"])
    return cost

# How many of the first Motes (a partial arrangement) have moved.
func _count_movers_prefix(cells: Array[Vector2i]) -> int:
    var movers := 0
    for i in cells.size():
        if cells[i] != mote_cells[i]:
            movers += 1
    return movers

func _cells_in_options(cells: Array[Vector2i], options: Array) -> bool:
    for i in cells.size():
        if not options[i].has(cells[i]):
            return false
    return true

# Moves Mote `mover` one step to `cell`. If another Mote stands there it is pushed
# one step in the same direction, and the Mote behind that one, and so on, until
# a free cell is reached. Returns the new arrangement, or an empty array if some
# pushed Mote cannot move that way (the cell is not one of its allowed options).
func _push_chain(current: Array[Vector2i], mover: int, cell: Vector2i, options: Array) -> Array[Vector2i]:
    var step := cell - current[mover]
    var result := current.duplicate()
    var target := cell
    var guard := 0
    while guard <= current.size():
        guard += 1
        var holder := -1
        for k in result.size():
            if k != mover and result[k] == target:
                holder = k
                break
        result[mover] = target
        if holder == -1:
            return result
        mover = holder
        target += step
        if not options[mover].has(target):
            break
    var none: Array[Vector2i] = []
    return none

# Improves a legal arrangement until nothing helps (or POLISH_PASSES sweeps).
func _polish(start: Array[Vector2i], options: Array, context: Dictionary) -> Array[Vector2i]:
    var current := start.duplicate()
    var current_score := _total_score(current, context)
    var current_movers := _count_movers(current)

    for pass_number in POLISH_PASSES:
        var improved := false
        for i in current.size():
            for cell in options[i]:
                if cell == current[i]:
                    continue

                # What does moving Mote i to `cell` give? If another Mote already
                # holds `cell`, that Mote has to move away.
                var holder := current.find(cell)
                var candidates: Array = []
                if holder == -1:
                    var plain := current.duplicate()
                    plain[i] = cell
                    candidates.append(plain)
                else:
                    for alternative in options[holder]:
                        if alternative == cell or current.has(alternative):
                            continue
                        var ejected := current.duplicate()
                        ejected[i] = cell
                        ejected[holder] = alternative
                        candidates.append(ejected)

                # A push chain: the occupant is pushed the same way, and so on.
                if holder != -1:
                    var pushed := _push_chain(current, i, cell, options)
                    if not pushed.is_empty():
                        candidates.append(pushed)

                for candidate in candidates:
                    if not _is_legal(candidate, context):
                        continue
                    var score := _total_score(candidate, context)
                    var movers := _count_movers(candidate)
                    if score < current_score or (score == current_score and movers < current_movers):
                        current = candidate
                        current_score = score
                        current_movers = movers
                        improved = true
                        break
        if not improved:
            break

    return current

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
        if not _navigation_space.is_free(cell + step):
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
    var drawn_link_color := BRIDGE_COLOR if formation_mode == FormationMode.BRIDGE else link_color
    var link_width := (LINK_WIDTH + 2.0 if formation_mode == FormationMode.BRIDGE else LINK_WIDTH) * _cell_scale()
    for edge in _link_edges():
        draw_line(motes[edge[0]].position, motes[edge[1]].position, Color(drawn_link_color, 0.18), link_width + 5.0 * _cell_scale(), true)
        draw_line(motes[edge[0]].position, motes[edge[1]].position, drawn_link_color, link_width, true)

    _draw_route()

# The links to draw: a minimal tree that connects every Mote through pairs at
# most LINK_DISTANCE apart (shortest links first, ties in Mote order). A bigger
# swarm shows N - 1 clear lines instead of a tangle, and still shows that the
# group is connected.
func _link_edges() -> Array:
    var edges: Array = []
    var count := mote_cells.size()
    if count < 2:
        return edges

    var in_tree := [0]
    while in_tree.size() < count:
        var best := []
        for i in in_tree:
            for j in count:
                if in_tree.has(j):
                    continue
                var gap := _cell_gap(mote_cells[i], mote_cells[j])
                if gap > LINK_DISTANCE:
                    continue
                if best.is_empty() or gap < best[0] or (gap == best[0] and (i < best[1] or (i == best[1] and j < best[2]))):
                    best = [gap, i, j]
        if best.is_empty():
            break
        edges.append([best[1], best[2]])
        in_tree.append(best[2])
    return edges

# BRIDGE feedback: the line the Motes are gathering into (outlined) and every
# hazard cell a Mote is currently standing over (filled amber, the supported
# crossing cell). Drawn under the Motes.
func _draw_bridge_support() -> void:
    if formation_mode != FormationMode.BRIDGE:
        return

    var size: float = world.cell_size
    if state == SwarmState.RECONFIGURING:
        for cell in bridge_targets:
            var rect := Rect2(Vector2(cell) * size, Vector2(size, size)).grow(-3.0 * _cell_scale())
            draw_rect(rect, BRIDGE_COLOR, false, 2.0)

    for mote in motes:
        var cell: Vector2i = world.world_to_cell(mote.position)
        if world.is_hazard(cell):
            var rect := Rect2(Vector2(cell) * size, Vector2(size, size))
            draw_rect(rect, Color(BRIDGE_COLOR, 0.35), true)
            draw_rect(rect.grow(-2.0 * _cell_scale()), BRIDGE_COLOR, false, 2.0)

# The line follows the group CENTER, because the whole swarm travels along it.
# Only the route is drawn: no goal circle or radius ring.
# Everything drawn on the overlay layer (above the obstacles): the sensor view, and the
# invalidated route while REPLANNING.
func _draw_overlay() -> void:
    _draw_sensor_view()
    _draw_invalid_route()

# The sensor view (key V): faint rays out to the sensing range, a small marker on each
# scanned cell colored by what the sensor found there (free ground, solid obstacle,
# hazard, dynamic obstacle), and a bright ring on the first thing each ray hit. Drawn
# from the latest reading, so it shows exactly what the sensors reported. Nothing is
# drawn when the view is off.
func _draw_sensor_view() -> void:
    if not sensor_view or sensor_reading.is_empty():
        return
    var cell_px: float = world.cell_size
    var center: Vector2 = world.cell_to_world(sensor_reading["center"])
    var scale := _cell_scale()
    for ray in sensor_reading["rays"]:
        var end: Vector2 = center
        for item in ray["cells"]:
            var point: Vector2 = world.cell_to_world(item["cell"])
            var color := _sensor_color(item["type"])
            if item["type"] != "EDGE":
                end = point      # the ray ends on the last cell it reached
            # The view never paints over a Mote (also while it glides): no marker under one.
            if not _under_a_mote(point):
                _overlay.draw_circle(point, maxf(1.8, 2.6 * scale), Color(color, 0.55))
        _draw_ray_line(center, end)
        var hit: Dictionary = ray["first_hit"]
        if hit["type"] != "NONE" and hit["type"] != "EDGE":
            var hit_point: Vector2 = world.cell_to_world(hit["cell"])
            _overlay.draw_arc(hit_point, cell_px * 0.36, 0.0, TAU, 24, Color(_sensor_color(hit["type"]), 0.95), maxf(1.5, 2.0 * scale), true)
    # the route cells the sensors are checking, as small diamonds
    var route: Dictionary = sensor_reading["route"]
    if not route.is_empty() and route["blocked"]:
        var cell_point: Vector2 = world.cell_to_world(route["cell"])
        var arm := cell_px * 0.3
        var diamond := PackedVector2Array([cell_point + Vector2(0, -arm), cell_point + Vector2(arm, 0), cell_point + Vector2(0, arm), cell_point + Vector2(-arm, 0), cell_point + Vector2(0, -arm)])
        _overlay.draw_polyline(diamond, Color(_sensor_color(route["type"]), 0.95), maxf(1.5, 2.0 * scale), true)

# The faint dashed ray from the center to the last cell it reached, drawn in short pieces
# that skip any cell a Mote stands on (so the rays pass BEHIND the swarm).
func _draw_ray_line(from: Vector2, to: Vector2) -> void:
    var length := from.distance_to(to)
    if length < 1.0:
        return
    var direction := (to - from) / length
    var scale := _cell_scale()
    var width := maxf(1.0, 1.5 * scale)
    var color := Color(SENSOR_FREE_COLOR, 0.28)
    var dash := 4.0 * scale + 1.0
    var at := 0.0
    while at < length:
        var piece_end := minf(at + dash, length)
        var middle := from + direction * ((at + piece_end) / 2.0)
        if not _under_a_mote(middle):
            _overlay.draw_line(from + direction * at, from + direction * piece_end, color, width, true)
        at += dash * 2.0

# True if `point` (a pixel position) is on a Mote's body or its accent ring.
func _under_a_mote(point: Vector2) -> bool:
    for mote in motes:
        if mote.position.distance_to(point) <= mote.radius + 3.0 * _cell_scale():
            return true
    return false

func _sensor_color(type: String) -> Color:
    match type:
        "OBSTACLE":
            return SENSOR_SOLID_COLOR
        "HAZARD":
            return SENSOR_HAZARD_COLOR
        "DYNAMIC":
            return SENSOR_DYNAMIC_COLOR
        "EDGE":
            return Color(0.6, 0.65, 0.75)
    return SENSOR_FREE_COLOR

# While REPLANNING: the route that became invalid, as a dashed line in the failure
# color, and a ring with a cross on the first center where it no longer works. Drawn on
# the overlay (a layer above the obstacles), so it is called when the overlay redraws.
func _draw_invalid_route() -> void:
    if state != SwarmState.REPLANNING or invalid_route.is_empty():
        return
    var width := maxf(2.0, 3.0 * _cell_scale())
    var color := Color(STATUS_BAD_COLOR, 0.8)
    var previous: Vector2 = world.cell_to_world(anchor_cell)
    for center in invalid_route:
        var point: Vector2 = world.cell_to_world(center)
        _overlay.draw_dashed_line(previous, point, color, width, 6.0 * _cell_scale() + 2.0, true)
        previous = point
    if invalid_cell != Vector2i(-1, -1):
        var mark: Vector2 = world.cell_to_world(invalid_cell)
        var radius: float = world.cell_size * 0.38
        _overlay.draw_arc(mark, radius, 0.0, TAU, 32, STATUS_BAD_COLOR, width, true)
        var arm := radius * 0.6
        _overlay.draw_line(mark + Vector2(-arm, -arm), mark + Vector2(arm, arm), STATUS_BAD_COLOR, width, true)
        _overlay.draw_line(mark + Vector2(-arm, arm), mark + Vector2(arm, -arm), STATUS_BAD_COLOR, width, true)

func _draw_route() -> void:
    if route.is_empty():
        return

    var points := PackedVector2Array([world.cell_to_world(route_start)])
    for center in route:
        points.append(world.cell_to_world(center))

    # Never thinner than 2.5 px, so the route stays readable on a bigger map.
    var route_width := maxf(2.5, 4.0 * _cell_scale())
    draw_polyline(points, Color(route_color, 0.34), route_width + 5.0 * _cell_scale(), true)
    draw_polyline(points, Color(route_color, 0.95), route_width + 1.0 * _cell_scale(), true)
    for point in points:
        draw_circle(point, route_width * 1.8, Color(route_color, 0.2))
        draw_circle(point, route_width * 1.05, route_color)
    var pulse_index := int(floor(_visual_time * 3.0)) % points.size()
    draw_circle(points[pulse_index], route_width * 1.8, Color("#F4EFFF"))
