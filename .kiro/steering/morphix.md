# Morphix project context

Morphix is a Godot 4.7.2 / GDScript multi-agent modular robotics simulation. It is a student portfolio project, so it stays visual, understandable and student-sized.

## Project focus

Morphix is focused on:

- Multiple modular robot units called Motes
- Coordinated navigation through grid-based environments
- Obstacle-aware decision-making
- Reconfiguration into formations such as lines, clusters and bridges
- Failure recovery and measurable experiments
- Keeping the system visual, understandable and student-sized

## Where the project is now (end of Phase 8, complete)

Phases 1 to 8 are complete and visually tested. Implemented:

- 24 x 13 grid, 48 px cells, `world.gd` as the single source of truth (grid size, blocked cells, start cell (5, 6), goal cell (20, 6), `is_free`, `cells_near`, `cluster_fits`, `free_cells_around`)
- Five obstacle cells at (10..14, 6)
- A three-Mote swarm controlled through a swarm manager (`swarm.gd`)
- Flexible soft-swarm behavior (Phase 7): no fixed formation offsets. The swarm has a group center (the anchor) and one cell per Mote. Each step it tries every combination of "stay or step one cell" for all Motes and picks the legal one with the lowest score (distance from the center, a comfortable gap between Motes, trailing the heading, keeping off walls, one Mote on the center, a cost for moving while travelling). Ties are broken by fewer movers, then a fixed order. No randomness. The old line of three Motes exists only as the starting arrangement and after R (`spawn_offsets`)
- Cohesion and connectivity rules: every Mote stays within the mode's radius of the center through free cells, and the Motes stay linked as one group (each within 2 cells of another)
- Safety rules: unique cells, never blocked or out of bounds, no two Motes swapping places, one cell per Mote per step. If no legal arrangement exists, the center does not advance
- Staggered movement: Motes start their glide one after another, front-most first (`stagger_delay`, default 0.05 s), with a faster glide (`glide_speed_scale`, default 1.6). A Mote entering a cell never starts before the Mote leaving it, so Motes never overlap. The logical cells are committed only when every Mote has arrived
- Continuous held-key manual movement of the whole group, with fixed key priority (up, down, left, right) and no diagonals
- Group-aware BFS (`pathfinder.gd`, `find_group_path`): plans the group center. Deterministic neighbor order, exposes `path_found` and `explored_count`. An optional "free cells needed around the center" argument lets a mode demand room
- Violet route visualization (line and dots along the center path). No goal circle or radius ring

Phase 8 (decision layer):

- Formation modes (`FormationMode`): FLEXIBLE is the default loose swarm (cohesion radius 3, gap 2). COMPACT is a tight cluster (gap 1): planning needs only 3 free cells within 1 step of the center, so it fits a 1-wide corridor; while travelling a Mote may trail up to 2 steps behind the center
- Strategy selection (`_run_planner`), deterministic: Space starts planning. 1) Try a FLEXIBLE route, which needs at least 6 free cells in the 3x3 block around every center (`FLEXIBLE_MIN_OPEN`), so it is not routed through a 1-wide corridor. 2) If none, check that a compact group fits around the current center and try a COMPACT route. 3) If neither works, NO_PATH with the reasons. The 6-of-9 threshold is a design choice, not a measured value
- Reconfiguration: after a COMPACT route is chosen, if the Motes are not already within 1 step of the center, the swarm enters RECONFIGURING. It gathers around the fixed center using ordinary one-cell steps with staggered glides (no teleporting), then checks it really is compact. If it cannot, STALLED. COMPACT_PULL makes compactness win over tie-breaks
- Finite-state controller (`SwarmState`): IDLE, MANUAL, PLANNING (about 0.4 s so it is readable), RECONFIGURING, NAVIGATING, SUCCESS, NO_PATH, STALLED. Arrow keys and Space are accepted in IDLE, MANUAL, SUCCESS, NO_PATH and STALLED, and ignored in PLANNING, RECONFIGURING and NAVIGATING. NO_PATH and STALLED preserve the current arrangement. R cancels every state and restores the starting swarm in FLEXIBLE mode
- Status label: a small label in the free strip below the grid shows the state and mode (for example "NAVIGATING (COMPACT)", "NO PATH: ..."). It is created in code
- Demo corridor scenario (off by default): the `demo_corridor` checkbox on the World node adds three solid wall columns (x = 16, 17, 18) with a single 1-wide corridor on row 6. The default map has only the five obstacles. The flag can be switched while the game runs (World rebuilds its blocked cells and obstacles, and the swarm restarts). The saved scene must keep `demo_corridor` off: do not commit `demo_corridor = true` in `main.tscn`
- World initialization order: `_enter_tree` builds the final blocked cells (scene cells + optional demo cells, de-duplicated), `_ready` spawns one obstacle scene per final cell, replacing any earlier ones

Single-cell BFS (`find_path`) still exists and shares the same BFS code.

## Next phase: bridge / support formation (Phase 9)

Phase 9 adds a BRIDGE formation mode and an off-by-default demo scenario with an unsupported gap. When flexible and compact strategies both fail, the swarm should evaluate forming a bridge (a contiguous line of Motes across the gap, using a clearly documented grid rule), form it visibly, cross, and report failure when there are not enough Motes or valid cells.

Not implemented yet: bridge behavior, failure recovery from disabled Motes, dynamic obstacles, sensors/raycasts, metrics, results dashboard, A*, automated tests in the repo, scenario files.

## Architecture notes

- `swarm.gd` is the only component that reads group input and decides group movement. It owns the Motes, their cells, the group center, the state machine, the formation mode and the planner. Group decisions are made as one decision, then executed with small staggered start delays.
- `mote.gd` only draws itself (IDLE cyan, MOVING yellow) and glides to a target position when told, after an optional start delay. It does not read input.
- `world.gd` owns the grid, obstacle information and the demo scenario. `grid.gd` draws the grid, start and goal.
- The brute-force arrangement search is meant for 3 to 4 Motes. A bigger swarm would need a smarter assignment method.
- On a long straight run on open ground, a formed arrangement holds its shape and translates, by design (no unnecessary reshuffling). The stagger adds the visible motion there.
- Motes still have a `CharacterBody2D` and colliders, as do obstacles. They are inactive because movement is decided by grid occupancy. Decide later whether to remove them.
- The status label shows the latest state only. Details are also printed to the Output panel.
- A route is planned once. If the world changes while navigating, the swarm stops with STALLED and does not replan.
- Godot rewrites `project.godot` (a blank line) and adds script UIDs to `main.tscn` when the editor saves. The UID lines are harmless. Do not commit the blank-line change or a saved `demo_corridor = true`.

## Working rules

- Do not rebuild the project. Preserve working features.
- Inspect files first and say which files will change. Do one small feature per task.
- Wait for approval on architecture-affecting changes.
- Run a Godot headless check after changes. Godot is at `/Applications/Godot.app/Contents/MacOS/Godot`.
- Keep temporary test scripts outside the repository.
- Do not claim a feature is done until it is tested. Do not invent metrics. Label unmeasured or unimplemented work as pending.
- Keep GDScript simple. Comments explain the robotics or algorithm reasoning.
- Do not add ROS, CUDA, PyTorch, C++, machine learning or hardware integration without explicit approval and a clear reason.
- Do not commit or push unless explicitly asked.
