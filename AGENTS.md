# Morphix project guidance

Morphix is a Godot 4.7.2 / GDScript student robotics simulation. It should stay visual, approachable, technically meaningful, and small enough for a student to understand.

## Project focus

Morphix simulates modular robots called Motes. A swarm coordinates on a deterministic grid, navigates obstacles, reconfigures into flexible, compact, or bridge formations, uses simulated local sensors, replans around changes, and recovers from deterministic Mote failures.

Preserve these qualities:

- Interactive and visual
- Cute, readable, and approachable
- Based on measured simulation behavior
- Clear enough for a student robotics project
- No generic game systems or large framework abstractions

## Architecture

- `swarm.gd` owns group input, movement decisions, the state machine, formations, planning, replanning, failures, recovery, and mission metrics integration.
- `mote.gd` only draws and glides an individual Mote. It does not read input or choose routes.
- `world.gd` is the source of truth for grid layout, obstacles, hazards, scenarios, and dynamic obstacles.
- `scenarios.gd` is deterministic scenario data.
- `multi_swarm_coordinator.gd` coordinates the opt-in two-swarm scenario using temporary reservations; permanent world occupancy remains owned by `world.gd`.
- `coordination_space.gd` provides a temporary coordinator-aware view without changing permanent obstacle or hazard predicates.
- `pathfinder.gd` contains the existing deterministic BFS reference planner.
- `sensor_suite.gd` provides deterministic grid-based local perception and never moves the swarm.
- `metrics.gd` stores measured experiment records; `metrics_dashboard.gd` displays them without making movement decisions.
- Visual geometry follows logical blocked cells. Drawings must never define navigation behavior.

## Behavior and visual rules

Do not change the meaning of existing pathfinding, sensor, failure, recovery, bridge, or formation logic without explicit approval.

Keep the established visual language:

- Dark navy background
- Cyan idle Motes
- Yellow moving Motes
- Violet routes
- Green goal state
- Amber bridge behavior
- Red failure and no-path state
- Pale sensor visualization
- Cool muted obstacle colors

Visual effects must represent real implemented behavior. Do not invent statistics, capabilities, or decorative indicators.

## Determinism and metrics

Behavior is deterministic: no randomness, noise, machine learning, or hidden estimates.

Metrics must come from actual simulation events. In particular:

- Mission time uses the simulation mission clock.
- Path length counts committed anchor/navigation steps; bridge line shifts count as one step.
- Cells explored come from actual BFS attempts, including failed strategy attempts.
- Blocked movement attempts are logical rejected movement requests, not physical collisions.
- Replans record their actual cause: dynamic change, sensor, failure, or layout.
- Failure and recovery records include actual Mote, location, trigger, time, outcome, and remaining active count.

## Workflow

- Work in the local repository using Codex and local VS Code tooling.
- Inspect files and `git status --short --branch` before editing.
- Read this file before architecture-affecting work.
- State the proposed files and architecture before making an architecture-affecting change, and wait for approval when required.
- Keep temporary test scripts outside the repository.
- Run `/Applications/Godot.app/Contents/MacOS/Godot --headless --path . --editor --quit` after changes.
- Run `git diff --check` and the relevant focused and regression tests.
- Do not claim behavior is complete until it is tested. Separate headless/tested behavior from visual behavior that still needs review.
- Do not commit or push unless the user explicitly asks.

## Scene and project hygiene

- Do not commit a saved scenario selection, demo flag, sealed large map, or changed swarm size in `main.tscn` unless explicitly intended.
- `project.godot` may receive an editor-generated blank-line change. Preserve and exclude unrelated formatting changes.
- New GDScript files should include their generated `.uid` files when the project tracks them.

## Current status

Phase 14 is implemented: measured experiment metrics, completed-run records, failure/recovery outcome wording, and a compact `M` dashboard are present. The dashboard is read-only and must not affect swarm behavior.

Phase 15 is complete. `astar_pathfinder.gd` mirrors the BFS API, and `pathfinder_comparison.gd` runs both algorithms on identical inputs and validates both paths. A* uses deterministic tie-breaking and is only used for comparison; BFS remains unchanged and authoritative for normal navigation. Comparison records stay outside normal mission records, and planning time is environment-sensitive.

Phase 16 is complete: the opt-in `multi_swarm` scenario coordinates exactly two independently measured swarms with distinct goals, deterministic reservation-based conflict handling, isolated failure recovery, and a compact dashboard summary. BFS remains authoritative for normal navigation, A* remains comparison-only, and `project.godot` stays excluded from commits when it contains only the pre-existing blank-line change.

Phase 17 is complete: the structured `C` mission-control panel validates scenario, swarm mode, size, formation preference, sensing, and mission label before launch. Configuration is stored separately from measured performance metrics; `AUTO` preserves existing behavior, BFS remains authoritative, A* remains comparison-only, and multi-swarm retains its fixed two-swarm safety rules.

Phase 18 is complete: Morphix has a polished matte robotics-lab presentation with clean identity-colored Motes, subtle depth, improved grid hierarchy, routes, goals, obstacles, mission control, and metrics panels. These are presentation-only changes; simulation semantics and deterministic results remain unchanged.

Phase 19 is next: final validation, documentation, screenshots, demo video, and resume-ready metrics. Future work should be proposed and approved before editing, with the same deterministic, student-sized, behavior-preserving workflow.
