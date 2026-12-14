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

## Where the project is now (end of Phase 7, complete)

Phase 7 is complete and visually tested. Implemented:

- 24 x 13 grid, 48 px cells, `world.gd` as the single source of truth (grid size, blocked cells, start cell (5, 6), goal cell (20, 6), `is_free`, `cells_near`, `cluster_fits`)
- Five obstacle cells at (10..14, 6)
- A three-Mote swarm controlled through a swarm manager (`swarm.gd`)
- Flexible soft-swarm behavior: there are no fixed formation offsets. The swarm has a group center (the anchor) and one cell per Mote. The Motes can form loose V shapes, staggered groups, triangles or compact clusters, and compress around obstacles. The old line of three Motes exists only as the starting arrangement and after R (`spawn_offsets`)
- Deterministic candidate scoring: each step the swarm tries every combination of "stay or step one cell" for all Motes and picks the legal one with the lowest score. The score balances distance from the center, a comfortable gap between Motes, trailing the heading, keeping off walls, one Mote standing on the center, and a cost for moving (only while travelling). Ties are broken by fewer movers, then a fixed order. No randomness
- Cohesion and connectivity rules: every Mote must stay within `cohesion_radius` (default 3) steps of the center through free cells, and the Motes must stay linked as one group (each within 2 cells of another)
- Safety rules: unique cells, never blocked or out of bounds, no two Motes swapping places, one cell per Mote per step. If no legal arrangement exists, the center does not advance
- Staggered movement: Motes start their glide one after another, front-most first (`stagger_delay`, default 0.05 s), with a faster glide (`glide_speed_scale`, default 1.6). A Mote entering a cell never starts before the Mote leaving it, so Motes never overlap. The logical cells are committed only when every Mote has arrived
- Continuous held-key manual movement of the whole group, with fixed key priority (up, down, left, right) and no diagonals
- Group-aware BFS (`pathfinder.gd`, `find_group_path`): plans the group center through places where the whole group can spread out. Deterministic neighbor order, exposes `path_found` and `explored_count`
- Space plans and follows the group route. Arrow keys are ignored while following
- Violet route visualization (line and dots along the center path). There is no goal circle or radius ring
- No-path handling (the swarm stays put), STALLED handling (the group could not keep up), and goal completion (printed once the swarm has settled)
- R resets the whole swarm, cancels navigation and clears the route
- Start and goal markers

Single-cell BFS (`find_path`) still exists and shares the same BFS code.

## Next phase: autonomous strategy selection and reconfiguration

The next phase (Phase 8) adds a deterministic decision layer: a finite-state controller and a strategy planner. When no route exists for the current flexible arrangement, the Motes should compare strategies (for example reorganize into a compact formation) and report failure clearly when none works. Bridge and support formations come after that.

Not implemented yet: autonomous strategy selection, reconfiguration into named formations, bridge behavior, failure recovery, dynamic obstacles, sensors/raycasts, metrics, results dashboard, A*, automated tests in the repo, scenarios.

## Architecture notes

- `swarm.gd` is the only component that reads group input and decides group movement. It owns the Motes, their cells, the group center and the navigation status. Group decisions are made as one decision, then executed with small staggered start delays.
- `mote.gd` only draws itself (IDLE cyan, MOVING yellow) and glides to a target position when told, after an optional start delay. It does not read input.
- `world.gd` owns the grid and obstacle information. `grid.gd` draws the grid, start and goal.
- The brute-force arrangement search is meant for 3 to 4 Motes. A bigger swarm would need a smarter assignment method.
- On a long straight run on open ground, a formed arrangement holds its shape and translates, by design (no unnecessary reshuffling). The stagger adds the visible motion there.
- Motes still have a `CharacterBody2D` and colliders, as do obstacles. They are inactive because movement is decided by grid occupancy. Decide later whether to remove them.
- Navigation messages (NO PATH, STALLED, GOAL REACHED) are printed to the Output panel only. There is no on-screen status label yet.
- A route is planned once. If the world changes afterward, navigation stops and does not replan.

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
