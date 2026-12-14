# Morphix project context

Morphix is a Godot 4.7.2 / GDScript multi-agent modular robotics simulation. It is a student portfolio project, so it stays visual, understandable and student-sized.

## Project focus

Morphix is a cute, visually appealing, and technically meaningful multi-agent robotics simulation. Multiple modular robots called Motes coordinate, navigate obstacles, reconfigure into formations and complete missions together.

Morphix is focused on:

- Multiple modular robot units called Motes
- Coordinated navigation through grid-based environments
- Obstacle-aware decision-making
- Reconfiguration into formations such as lines, clusters and bridges
- Failure recovery and measurable experiments
- Keeping the system visual, understandable and student-sized

Long-term mission idea: a user gives the swarm a mission such as "Move the swarm from the start area to the destination. Avoid solid obstacles. Reconfigure when needed. Use a bridge if the environment contains an unsupported gap." The swarm then evaluates the environment, chooses a strategy, reconfigures, navigates, and reports success or failure.

## Visual direction

The look should feel friendly, polished, smart, futuristic, readable and slightly cute. Hard rule: visual effects must represent real implemented behavior. Do not add decorative features that imply capabilities the simulation does not have (for example, no sensor cones before sensors exist, no metrics widgets before metrics are measured). Keep the existing colors: Motes are cyan when still and yellow when moving, the route is violet, the goal is green, hazard cells are red with hatching, and the bridge is amber. A full visual-polish phase comes later; until then only add visuals that explain real behavior.

## Where the project is now (end of Phase 9, complete)

Phases 1 to 9 are complete and visually tested. Implemented:

- 24 x 13 grid, 48 px cells, `world.gd` as the single source of truth (grid size, blocked cells, hazard cells, start cell (5, 6), goal cell (20, 6), `is_free`, `is_hazard`, `cells_near`, `cluster_fits`, `free_cells_around`, the bridge rule)
- Five obstacle cells at (10..14, 6)
- A three-Mote swarm controlled through a swarm manager (`swarm.gd`)
- Flexible soft-swarm behavior (Phase 7): no fixed formation offsets. The swarm has a group center (the anchor) and one cell per Mote. Each step it tries every combination of "stay or step one cell" for all Motes and picks the legal one with the lowest score (distance from the center, a comfortable gap between Motes, trailing the heading, keeping off walls, one Mote on the center, a cost for moving while travelling). Ties are broken by fewer movers, then a fixed order. No randomness. The old line of three Motes exists only as the starting arrangement and after R (`spawn_offsets`)
- Cohesion and connectivity rules: every Mote stays within the mode's radius of the center through free cells, and the Motes stay linked as one group (each within 2 cells of another)
- Safety rules: unique cells, never blocked, hazard (except in BRIDGE mode) or out of bounds, no two Motes swapping places, one cell per Mote per step
- Staggered movement: Motes start their glide one after another, front-most first (`stagger_delay`, default 0.05 s), with a faster glide (`glide_speed_scale`, default 1.6). A Mote entering a cell never starts before the Mote leaving it, so Motes never overlap. The logical cells are committed only when every Mote has arrived
- Continuous held-key manual movement of the whole group, with fixed key priority (up, down, left, right) and no diagonals
- Group-aware BFS (`pathfinder.gd`): `find_group_path` for the swarm center, `find_bridge_path` for a bridge line, `find_path` for a single cell. Deterministic neighbor order, exposes `path_found` and `explored_count`
- Violet route visualization (line and dots along the center path)

Phase 8 (decision layer):

- Formation modes: FLEXIBLE (default loose swarm, cohesion radius 3, gap 2), COMPACT (tight cluster, gap 1, fits a 1-wide corridor), BRIDGE (see below)
- Strategy selection (`_run_planner`), deterministic: Space starts planning. 1) FLEXIBLE route (needs at least 6 free cells in the 3x3 block around every center, `FLEXIBLE_MIN_OPEN`; a design choice, not a measured value). 2) COMPACT route, after checking a compact group fits around the current center. 3) BRIDGE, only when the world has hazard cells. 4) Otherwise NO_PATH with the reasons
- Reconfiguration: gathers into the chosen formation around a fixed center using ordinary one-cell steps with staggered glides (no teleporting), then checks the formation really exists, else STALLED
- Finite-state controller (`SwarmState`): IDLE, MANUAL, PLANNING (about 0.4 s so it is readable), RECONFIGURING, NAVIGATING, SUCCESS, NO_PATH, STALLED. Arrow keys and Space are accepted in IDLE, MANUAL, SUCCESS, NO_PATH and STALLED, ignored in PLANNING, RECONFIGURING and NAVIGATING. NO_PATH and STALLED preserve the arrangement. R cancels every state and restores the starting swarm in FLEXIBLE mode
- Status label in the free strip below the grid, for example "NAVIGATING (COMPACT)", "RECONFIGURING -> BRIDGE", "GOAL REACHED", "NO PATH: ..."
- Demo scenarios, both OFF by default and switchable while the game runs (World rebuilds its layout and the swarm restarts): `demo_corridor` adds three solid wall columns (x = 16, 17, 18) with a 1-wide corridor on row 6 (needs COMPACT). `demo_bridge` adds a hazard strip (x = 16, 17, every row) (needs BRIDGE). Use one at a time. Never commit `demo_corridor = true` or `demo_bridge = true` in `main.tscn`: the Godot editor saves the checkbox state into the scene, so remove it before committing

Phase 9 (bridge formation prototype):

- Hazard cells: unsupported cells, separate from solid obstacles (`World.hazard_cells`, `is_hazard`). They are not blocked, but `is_free` excludes them, so FLEXIBLE, COMPACT, manual movement and every arrangement search treat them as impassable. A solid obstacle in the same cell wins. The default map has no hazard cells and never attempts a bridge
- Bridge support rule (`World.bridge_line_valid`, one place): a BRIDGE is a straight, contiguous line of Motes along the crossing direction. It is valid when every cell is on the grid and not solid (hazard cells allowed) and at least one Mote stands on solid ground (the anchor). The Motes over hazard cells are supported through that anchor, so a gap of W hazard cells needs at least W + 1 Motes
- Bridge planning: the line points along the dominant axis toward the goal. Start lines (all on solid ground, within 2 cells of the center, least Mote movement first) are tried in order, and the BFS searches line positions. Failures say "a bridge needs at least N Motes (have M)", "no room for a bridge line" or "no bridge route exists". A swarm that stopped on a bridge (STALLED) can resume from the line it already stands in
- Bridge execution: the Motes gather into the line (RECONFIGURING -> BRIDGE), then the whole line moves one cell at a time (NAVIGATING (BRIDGE)), always a valid anchored line at each committed step. A bridge line never tidies itself
- Visuals: hazard cells are dark red with hatching (`grid.gd`); hazard cells a Mote currently stands over are filled amber, bridge links are amber, and the line being formed is outlined amber (`swarm.gd`)
- Limitation: the bridge is a 2D grid abstraction, not a physics or structural model. Support is checked at each committed step, not mid-glide. One bridge type only (a straight line). The line moves as a whole

Single-cell BFS (`find_path`) still exists and shares the same BFS code.

## Roadmap

- Phase 10 (next): scalable multi-Mote swarms. A configurable swarm size (3 to 8, default 5) with a configurable spawn arrangement, a more scalable deterministic assignment method than the brute-force search (which is only suitable for 3 to 4 Motes), formation rules that use the real swarm size, and small visuals for scale (subtle per-Mote accents, a swarm-count display). All formation modes, strategy selection and R must keep working
- After Phase 10, in this order: dynamic obstacles (with replanning during a mission), sensors (visuals only once they are real), failure recovery from disabled Motes, a metrics dashboard (only measured values), then a visual-polish phase and the mission interface
- Not implemented yet: dynamic obstacles, replanning, sensors/raycasts, disabled or failed Motes, metrics, results dashboard, A*, natural-language mission commands, automated tests in the repo, scenario files

## Architecture notes

- `swarm.gd` is the only component that reads group input and decides group movement. It owns the Motes, their cells, the group center, the state machine, the formation mode and the planner. Group decisions are made as one decision, then executed with small staggered start delays.
- `mote.gd` only draws itself (IDLE cyan, MOVING yellow) and glides to a target position when told, after an optional start delay. It does not read input.
- `world.gd` owns the grid, obstacle and hazard information, the bridge rule and the demo scenarios. `grid.gd` draws the grid, hazard strip, start and goal.
- The brute-force arrangement search is meant for 3 to 4 Motes. A bigger swarm would need a smarter assignment method.
- On a long straight run on open ground, a formed arrangement holds its shape and translates, by design (no unnecessary reshuffling). The stagger adds the visible motion there.
- Motes still have a `CharacterBody2D` and colliders, as do obstacles. They are inactive because movement is decided by grid occupancy. Decide later whether to remove them.
- The status label shows the latest state only. Details are also printed to the Output panel.
- A route is planned once. If the world changes while navigating, the swarm stops with STALLED and does not replan.
- Godot rewrites `project.godot` (a blank line) and adds script UIDs to `main.tscn` when the editor saves. The UID lines are harmless. Do not commit the blank-line change or a saved demo flag.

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
