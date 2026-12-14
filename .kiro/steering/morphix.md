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

## Where the project is now (end of Phase 6)

Implemented and visually tested:

- 24 x 13 grid, 48 px cells, `world.gd` as the single source of truth (grid size, blocked cells, start cell (5, 6), goal cell (20, 6), cell helpers, `formation_fits`)
- Five obstacle cells at (10..14, 6)
- A three-Mote swarm controlled through a swarm manager (`swarm.gd`)
- Rigid formation movement: the Motes move as one horizontal line (offsets (-1,0), (0,0), (1,0) around an anchor cell)
- Formation-aware path validation: before every move, and for every cell the planner explores, ALL Motes' cells must be in bounds, not blocked and not overlapping. If any cell is invalid, nobody moves, so the group cannot split or partially enter an obstacle
- Continuous held-key manual movement of the whole group, with fixed key priority (up, down, left, right) and no diagonals
- Group-aware BFS (`pathfinder.gd`, `find_group_path`): plans the anchor through positions where the whole formation fits. Deterministic neighbor order, exposes `path_found` and `explored_count`
- Space plans and follows the group route; all Motes move together
- Manual movement is disabled (arrow keys ignored) during autonomous navigation
- Group route visualization: violet line along the anchor path, with outlines of the formation's cells at the goal
- No-path handling: the formation stays put and NO PATH is printed
- Group goal completion: the group stops centered at the goal and GOAL REACHED is printed
- R resets the whole formation, cancels navigation and clears the route
- Start and goal markers

Single-cell BFS (`find_path`) still exists and shares the same BFS code.

## Next phase: flexible formations

The rigid line formation is only an intermediate foundation. Morphix should not permanently behave like Motes attached in a line. The next phase (Phase 7) is a flexible, cohesive swarm: Motes keep unique cells and stay close together, but their relative positions can change, compress or shift around obstacles, deterministically.

Not implemented yet: flexible formations, formation switching, bridge behavior, strategy selection between detour and bridge, failure recovery, dynamic obstacles, sensors/raycasts, metrics, results dashboard, A*, automated tests in the repo, scenarios.

## Architecture notes

- `swarm.gd` is the only component that reads group input and decides group movement. It owns the Motes, their cells, the formation offsets and the anchor cell. It moves every Mote at once and commits the new anchor only when all have arrived.
- `mote.gd` only draws itself (IDLE cyan, MOVING yellow) and glides to a target position when told. It does not read input.
- `world.gd` owns the grid and obstacle information. `grid.gd` draws the grid, start and goal.
- Motes still have a `CharacterBody2D` and colliders, as do obstacles. They are inactive because movement is decided by grid occupancy. Decide later whether to remove them.
- Navigation messages (NO PATH, GOAL REACHED) are printed to the Output panel only. There is no on-screen status label yet.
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
