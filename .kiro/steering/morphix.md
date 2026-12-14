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

## Where the project is now (end of Phase 5)

Implemented and visually tested:

- 24 x 13 grid, 48 px cells, `world.gd` as the single source of truth (grid size, blocked cells, start cell (5, 6), goal cell (20, 6), cell helpers)
- Five obstacle cells at (10..14, 6)
- Multiple Motes controlled through a swarm manager (`swarm.gd`)
- Three Motes currently move as one rigid horizontal line formation (offsets (-1,0), (0,0), (1,0) around an anchor cell)
- Before every move the swarm validates ALL target cells (in bounds, not blocked, no overlap). If any cell is invalid, nobody moves, so the group cannot split or partially enter an obstacle
- Continuous held-key movement of the whole group, cell by cell, with fixed key priority (up, down, left, right) and no diagonals
- R resets the entire formation to its starting arrangement
- Start and goal markers

Foundation only, not yet group planning:

- `pathfinder.gd` contains single-cell BFS (deterministic neighbor order, `path_found`, `explored_count`). It still works on its own but is not yet group BFS. Pressing Space currently only prints that group BFS is not implemented.

Not implemented yet: group BFS, formation switching, bridge behavior, strategy selection, failure recovery, metrics, results dashboard, sensors/raycasts, A*, automated tests in the repo, scenarios.

## Architecture notes

- `swarm.gd` is the only component that reads group input and decides group movement. It owns the Motes, their cells, the formation offsets and the anchor cell. It moves every Mote at once and commits the new anchor only when all have arrived.
- `mote.gd` only draws itself (IDLE cyan, MOVING yellow) and glides to a target position when told. It does not read input.
- `world.gd` owns the grid and obstacle information. `grid.gd` draws the grid, start and goal.
- Motes still have a `CharacterBody2D` and colliders, as do obstacles. They are inactive because movement is decided by grid occupancy. Decide later whether to remove them.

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
