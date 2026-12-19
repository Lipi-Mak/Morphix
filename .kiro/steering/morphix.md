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

The look should feel friendly, polished, smart, futuristic, readable and slightly cute. Hard rule: visual effects must represent real implemented behavior. Do not add decorative features that imply capabilities the simulation does not have (for example, no sensor cones before sensors exist, no metrics widgets before metrics are measured). Keep the existing colors: Motes are cyan when still and yellow when moving, the route is violet, the goal is green, hazard cells are red with hatching, and the bridge is amber. Obstacles use cool, muted slate, blue, teal, lavender and sage tones (`obstacle.gd`, `COLORS`) so none of them can be mistaken for those reserved colors. A full visual-polish phase comes later; until then only add visuals that explain real behavior.

## Where the project is now (end of Phase 10, complete)

Phases 1 to 10 are complete and visually tested. Implemented:

- Default map: 24 x 13 grid, 48 px cells, `world.gd` as the single source of truth (grid size, blocked cells, hazard cells, start cell (5, 6), goal cell (20, 6), `is_free`, `is_hazard`, `cells_near`, `cluster_fits`, `free_cells_around`, the bridge rule). Five obstacle cells at (10..14, 6), drawn as plain squares. All demo flags are off and `swarm_size` is 5
- A swarm of 5 Motes by default, controlled through a swarm manager (`swarm.gd`). The size is configurable from 3 to 8 (see Phase 10)
- Flexible soft-swarm behavior (Phase 7): no fixed formation offsets. The swarm has a group center (the anchor) and one cell per Mote. Each step it picks the legal arrangement with the lowest score (distance from the center, a comfortable gap between Motes, trailing the heading, keeping off walls, one Mote on the center, a cost for moving while travelling). Ties are broken by fewer movers, then a fixed order. No randomness. The starting arrangement comes from `SPAWN_PATTERN` (or `spawn_offsets`) and is restored by R
- Cohesion and connectivity rules: every Mote stays within the mode's radius of the center through free cells, and the Motes stay linked as one group (each within 2 cells of another)
- Safety rules: unique cells, never blocked, hazard (except in BRIDGE mode) or out of bounds, no two Motes swapping places, one cell per Mote per step
- Staggered movement: Motes start their glide one after another, front-most first (`stagger_delay`, default 0.05 s, never more than 0.12 s in total per step), with a faster glide (`glide_speed_scale`, default 1.6). A Mote entering a cell never starts before the Mote leaving it, so Motes never overlap. The logical cells are committed only when every Mote has arrived
- Continuous held-key manual movement of the whole group, with fixed key priority (up, down, left, right) and no diagonals
- Group-aware BFS (`pathfinder.gd`): `find_group_path` for the swarm center, `find_bridge_path` for a bridge line, `find_path` for a single cell. Deterministic neighbor order. It exposes `path_found`, `explored_count` and `path_length` (steps in the path, shortest by construction) for future metrics. BFS stays the correctness reference. There is no A*
- Violet route visualization (line and dots along the center path)

Phase 8 (decision layer):

- Formation modes: FLEXIBLE (default loose swarm, cohesion radius 3, gap 2), COMPACT (tight cluster, gap 1, planning radius max(1, N / 2) so it fits a 1-wide corridor), BRIDGE (see below)
- Strategy selection (`_run_planner`), deterministic: Space starts planning. 1) FLEXIBLE route (needs at least 6 free cells in the 3x3 block around every center, `FLEXIBLE_MIN_OPEN`; a design choice, not a measured value). 2) COMPACT route, after checking a compact group fits around the current center. 3) BRIDGE, only when the world has hazard cells. 4) Otherwise NO_PATH with the reasons
- Reconfiguration: gathers into the chosen formation around a fixed center using ordinary one-cell steps with staggered glides (no teleporting), then checks the formation really exists, else STALLED
- Finite-state controller (`SwarmState`): IDLE, MANUAL, PLANNING (about 0.4 s so it is readable), RECONFIGURING, NAVIGATING, SUCCESS, NO_PATH, STALLED, and SPAWN_FAILED (Phase 10: the requested swarm does not fit around the start). Arrow keys and Space are accepted in IDLE, MANUAL, SUCCESS, NO_PATH and STALLED, ignored in PLANNING, RECONFIGURING and NAVIGATING. NO_PATH and STALLED preserve the arrangement. R cancels every state and restores the starting swarm in FLEXIBLE mode
- Status label in the free strip below the grid, for example "NAVIGATING (COMPACT)", "RECONFIGURING -> BRIDGE", "GOAL REACHED", "NO PATH: ...". A count label at the right end of the strip shows for example "5 MOTES  FLEXIBLE"

Phase 9 (bridge formation prototype):

- Hazard cells: unsupported cells, separate from solid obstacles (`World.hazard_cells`, `is_hazard`). They are not blocked, but `is_free` excludes them, so FLEXIBLE, COMPACT, manual movement and every arrangement search treat them as impassable. A solid obstacle in the same cell wins. The default map has no hazard cells and never attempts a bridge
- Bridge support rule (`World.bridge_line_valid`, one place): a BRIDGE is a straight, contiguous line of Motes along the crossing direction. It is valid when every cell is on the grid and not solid (hazard cells allowed) and at least one Mote stands on solid ground (the anchor). The Motes over hazard cells are supported through that anchor, so a gap of W hazard cells needs at least W + 1 Motes
- Bridge planning: the line points along the dominant axis toward the goal. Start lines (all on solid ground, within 2 cells of the center, least Mote movement first) are tried in order, and the BFS searches line positions. Failures say "a bridge needs at least N Motes (have M)", "no room for a bridge line" or "no bridge route exists". A swarm that stopped on a bridge (STALLED) can resume from the line it already stands in
- Bridge execution: the Motes gather into the line (RECONFIGURING -> BRIDGE), then the whole line moves one cell at a time (NAVIGATING (BRIDGE)), always a valid anchored line at each committed step. Sideways steps of the line start with no stagger so the line stays straight over the hazard
- Visuals: hazard cells are dark red with hatching (`grid.gd`); hazard cells a Mote currently stands over are filled amber, bridge links are amber, and the line being formed is outlined amber (`swarm.gd`)
- Limitation: the bridge is a 2D grid abstraction, not a physics or structural model. Support is checked at each committed step, not mid-glide. One bridge type only (a straight line). The line moves as a whole

Phase 10 (scalable swarms and multi-cell environments):

- Configurable swarm size: `swarm_size` from 3 to 8, default 5 (`SWARM_MIN`, `SWARM_MAX`). The start arrangement grows from a line of 3 to a T, a plus-shaped cross and a rounded 3 x 3 cluster. If it does not fit around the start, the closest free cells are used, and if even that fails the state is SPAWN_FAILED with the reason. A different size restarts the swarm. Formation rules (compact radius, regroup and reconfiguration step limits, bridge checks) use the real swarm size
- Scalable deterministic assignment: for up to `exact_search_max` (4) Motes the swarm still tries every "stay or step" combination (exact). Above that it uses a beam search (`BEAM_WIDTH` 60) followed by polish passes (single moves, ejections, push chains). On 754 compared situations (temporary test, not in the repo) the scalable method matched the exact result in 752. No randomness
- Per-Mote ring accents (`ACCENT_COLORS`) tell Motes apart without changing the cyan and yellow state colors. Links are drawn as a minimal tree (N - 1 lines) so a big swarm does not look like a tangle
- Bridge crossing with a final formation: the bridge line must be able to end completely on solid ground. If it cannot (7 or 8 Motes on the default 24 x 13 bridge demo, which has only 6 solid columns beyond the strip) the planner refuses with NO_PATH instead of stopping halfway. After the whole line is on solid ground the swarm reconfigures into FLEXIBLE around the goal if it fits, else COMPACT ("RECONFIGURING -> FLEXIBLE" or "-> COMPACT"), using ordinary one-cell steps. GOAL REACHED is shown only after that formation settles. If neither fits, the swarm keeps the bridge line and reports STALLED. A Mote that is still farther from the goal than the cohesion region (the tail of a long line on a wide grid) may step inward during this gather only (`finishing_bridge`)
- Obstacle-shape abstraction (important): blocked cells are the logical source of truth. A shape is only how an obstacle is DRAWN, and nothing about the drawing, a collider or a shape decides blocking. `World.obstacles` lists every obstacle (shape, top-left cell, relative footprint, absolute cells), and `blocked_cells` is the union of their cells. Pathfinding, movement and the arrangement search read `blocked_cells` only
- Multi-cell footprints (`footprints.gd`, logic only, no drawing): SQUARE and RECTANGLE blocks, TRIANGLE (staircase of cells), CIRCLE (disk of cells), QUADRILATERAL (kite, 4 x 6), L_SHAPE (3 x 3) and IRREGULAR (5 x 5 blob), each optionally turned by quarter turns. Footprints are sorted lists of cells, deterministic, always one connected piece. `World.resolve_obstacles` rejects a whole obstacle (and reports it in `layout_problems`) if it overlaps another, leaves the grid, covers the start or goal, or has no valid footprint for its size
- Drawing (`obstacle.gd`): a single-cell obstacle is drawn inside its cell with a small margin. A multi-cell obstacle is drawn as its footprint polygon, or as the ideal triangle, circle or kite CLIPPED to the footprint, so the drawing can never reach a cell that is not blocked. A faint tint marks every blocked footprint cell. The weakest footprint cells are only partly covered by the drawn shape (kite tip about 15%, circle about 22%, triangle diagonal about 31%); the tint shows they are blocked
- Default map: five plain square obstacles. `obstacle_shapes` (an export on World) can override the look of single cells. The look never changes what is blocked
- Demo scenarios, all OFF by default, switchable while the game runs (World rebuilds its layout and the swarm restarts). Only ONE can be on: switching one on switches the others off, and a scene saved with several on keeps the first of bridge, corridor, shapes, large_map. `world.gd` is a `@tool` script only so this also works in the Inspector
  - `demo_corridor`: three solid wall columns (x = 16, 17, 18) with a 1-wide corridor on row 6 (needs COMPACT)
  - `demo_bridge`: a hazard strip (x = 16, 17, every row) (needs BRIDGE)
  - `demo_shapes`: 19 single-cell obstacles of the five single-cell shapes (the default five cells plus 14 scattered ones), a fixed table (`DEMO_SHAPE_CELLS`). A deterministic robustness-test scenario, not a random or final environment
  - `demo_large_map`: 32 x 20 grid of 30 px cells (960 x 600 px, `large_*` exports), start (2, 10), goal (29, 10), 19 multi-cell obstacles (`LARGE_OBSTACLES`: 5 squares, 4 rectangles, 4 triangles, 3 L-shapes, 1 circle, 1 kite, 1 irregular) with 152 blocked cells, two barriers that force a snaking route. The default grid size, start and goal come back when it is switched off. Measured with BFS: the shortest path is 41 steps (27 in a straight line). The grid is left-aligned and leaves an empty 192 px band on the right
  - `large_map_sealed`: a modifier of `demo_large_map`, not a fifth demo. It walls the goal in (22 obstacles, 165 blocked cells) so the large map has an intentionally unsolvable layout (NO_PATH). It does nothing while the large map is off
  - The five-shape table and the large-map table are fixed, hand-made test layouts. They are not random and not the final named environments
- Everything scales with the cell size: Motes (radius and glide speed, so crossing a cell takes the same time), link and route widths, markers, and the status strip below the grid
- Never commit a saved `demo_*` flag, `large_map_sealed = true` or a `swarm_size` in `main.tscn`: the Godot editor writes the checkbox state into the scene, so check `git diff main.tscn` before committing and restore it

Single-cell BFS (`find_path`) still exists and shares the same BFS code.

## Roadmap

- Phase 11 (next): realistic scenarios and dynamic replanning. Named, deterministic scenarios (baseline open map, warehouse shelves, debris field, narrow corridor, unsupported gap, dynamic blockage), each defining grid size, start, goal, obstacle footprints and shapes with meaning (rectangles as shelves or walls, L-shapes as barriers, circles as pillars, triangles as debris, irregular footprints as rubble), hazard cells and whether dynamic obstacles are on. Deterministic dynamic obstacles (appear, disappear or move on a fixed trigger, never random), a REPLANNING state that stops the swarm safely, invalidates the route, re-runs FLEXIBLE, COMPACT and BRIDGE selection and continues or ends in NO_PATH or STALLED, with the replanning count and the replacement strategy tracked. The default map stays simple
- After Phase 11, in this order: sensors (visuals only once they are real), failure recovery from disabled Motes, a metrics dashboard (only measured values), then a visual-polish phase and the mission interface
- Not implemented yet: dynamic obstacles, replanning, a named-scenario system, sensors/raycasts, disabled or failed Motes, metrics, results dashboard, A*, natural-language mission commands, automated tests in the repo

## Architecture notes

- `swarm.gd` is the only component that reads group input and decides group movement. It owns the Motes, their cells, the group center, the state machine, the formation mode and the planner. Group decisions are made as one decision, then executed with small staggered start delays.
- `mote.gd` only draws itself (IDLE cyan, MOVING yellow, a per-Mote accent ring) and glides to a target position when told, after an optional start delay. It does not read input. It resizes itself for the grid's cell size.
- `world.gd` owns the grid, the obstacle list and footprints, hazard information, the bridge rule and the demo scenarios. `footprints.gd` only says which cells a footprint covers. `obstacle.gd` only draws. `grid.gd` draws the grid, hazard strip, start and goal.
- Visual geometry stays separate from navigation logic: the drawing follows the blocked cells, never the other way round.
- On a long straight run on open ground, a formed arrangement holds its shape and translates, by design (no unnecessary reshuffling). The stagger adds the visible motion there.
- Motes and single-cell obstacles still have a `CharacterBody2D` or `StaticBody2D` and colliders. They are inactive because movement is decided by grid occupancy. Multi-cell obstacles drop the leftover collider. Decide later whether to remove the rest.
- The status label shows the latest state only. Details are also printed to the Output panel.
- A route is planned once. If the world changes while navigating, the swarm stops with STALLED and does not replan (Phase 11 changes this).
- Godot rewrites `project.godot` (a blank line) and adds script UIDs when the editor saves. Script `.uid` files are tracked, so a new script's `.uid` file is committed with it. Do not commit the blank-line change in `project.godot` or a saved demo flag in `main.tscn`.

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
