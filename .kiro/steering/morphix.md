# Morphix project context

Morphix is a Godot 4.7.2 / GDScript simulation. It is a student portfolio project, so it stays visual, understandable and student-sized.

## Project focus

Morphix is focused on:

- Multiple modular robot units called Motes
- Coordinated navigation through grid-based environments
- Obstacle-aware decision-making
- Reconfiguration into formations such as lines, clusters and bridges
- Failure recovery and measurable experiments
- Keeping the system visual, understandable and student-sized

## Where the project is now

The current single-Mote BFS navigation is only a foundation for the future multi-Mote swarm planner. It is not the end goal.

Implemented and visually tested (Phase 4):

- 24 x 13 grid, 48 px cells, `world.gd` as the single source of truth
- Blocked cells, start cell (5, 6), goal cell (20, 6)
- One Mote moving cell to cell, with held-key continuous movement
- BFS pathfinding (`pathfinder.gd`), Space to plan and follow, R to reset
- Planned-path drawing

Planned, not implemented yet: A*, sensors/raycasts, a finite-state controller, multiple Motes, formations, failure recovery, scenarios, metrics, a results dashboard, automated tests.

## Architecture notes

- `world.gd` owns grid size, blocked cells, start/goal and the cell helpers (`in_bounds`, `is_blocked`, `cell_to_world`, `world_to_cell`). Other scripts ask the World instead of keeping their own copies.
- `pathfinder.gd` is BFS with a fixed neighbor order (up, down, left, right), so results are deterministic. It exposes `path_found` and `explored_count` for later metrics.
- `mote.gd` moves by grid occupancy, not physics. The `CharacterBody2D` and obstacle colliders are still present but inactive. Decide later whether to remove them.
- Single-Mote assumptions to revisit for multiple Motes: `mote.gd` reads one `$"../World"`, `grid.gd` reads one `$"../Mote"`, and path state lives inside the Mote.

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
