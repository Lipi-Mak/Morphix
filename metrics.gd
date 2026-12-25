extends RefCounted

# One measured experiment record. The swarm owns the event boundaries; this small
# component only stores facts that were observed there so the dashboard and tests
# read the same data.
signal changed

var current: Dictionary = {}
var completed_runs: Array[Dictionary] = []
var pathfinder_comparisons: Array[Dictionary] = []
var overall_current: Dictionary = {}
var next_run_id := 1

func _blank_record() -> Dictionary:
	return {
		"run_id": 0,
		"scenario": "",
		"scenario_title": "",
		"result": "RUNNING",
		"mission_time": 0.0,
		"path_length": 0,
		"committed_steps": 0,
		"reconfiguration_steps": 0,
		"recovery_closing_steps": 0,
		"cells_explored": 0,
		"explored_by_strategy": {"FLEXIBLE": 0, "COMPACT": 0, "BRIDGE": 0},
		"planning_attempts": [],
		"replans": 0,
		"replan_causes": {},
		"replan_log": [],
		"blocked_attempts": 0,
		"blocked_by_kind": {"MANUAL": 0, "AUTONOMOUS": 0},
		"conflict_waits": 0,
		"conflict_replans": 0,
		"failure_count": 0,
		"failure_log": [],
		"recovery_count": 0,
		"recovery_log": [],
		"last_recovery_status": "",
		"strategies": [],
		"formation_changes": [],
		"initial_motes": 0,
		"active_motes": 0,
		"final_active_motes": 0,
		"sensor_replans": 0,
		"sensor_range": 0,
		"mission_configuration": {},
		"first_sensor_detection": "",
		"events": []
	}

func reset_current() -> void:
	current = _blank_record()
	changed.emit()

func start_mission(scenario: String, title: String, mote_count: int, sensor_range: int, configuration: Dictionary = {}) -> void:
	current = _blank_record()
	current["run_id"] = next_run_id
	next_run_id += 1
	current["scenario"] = scenario
	current["scenario_title"] = title
	current["initial_motes"] = mote_count
	current["active_motes"] = mote_count
	current["final_active_motes"] = mote_count
	current["sensor_range"] = sensor_range
	current["mission_configuration"] = configuration.duplicate(true)
	record_event("Mission started")
	changed.emit()

func is_running() -> bool:
	return not current.is_empty() and current.get("result", "") == "RUNNING"

func record_event(text: String) -> void:
	if current.is_empty():
		return
	current["events"].append(text)
	if current["events"].size() > 18:
		current["events"].pop_front()
	changed.emit()

func record_planning(strategy: String, explored: int, found: bool, route_length: int) -> void:
	if current.is_empty():
		return
	var totals: Dictionary = current["explored_by_strategy"]
	totals[strategy] = int(totals.get(strategy, 0)) + explored
	current["cells_explored"] = int(current["cells_explored"]) + explored
	current["planning_attempts"].append({
		"strategy": strategy,
		"explored": explored,
		"found": found,
		"route_length": route_length})
	record_event("%s planning %s (%d cells explored)" % [strategy, "found a route" if found else "found no route", explored])

func record_strategy(strategy: String) -> void:
	if current.is_empty() or strategy == "":
		return
	var strategies: Array = current["strategies"]
	if strategies.is_empty() or strategies.back() != strategy:
		strategies.append(strategy)
		record_event("Strategy selected: " + strategy)

func record_formation_change(formation: String) -> void:
	if current.is_empty() or formation == "":
		return
	var changes: Array = current["formation_changes"]
	if changes.is_empty() or changes.back() != formation:
		changes.append(formation)

func record_movement(kind: String, strategy: String) -> void:
	if current.is_empty():
		return
	current["committed_steps"] = int(current["committed_steps"]) + 1
	if kind == "NAVIGATION":
		current["path_length"] = int(current["path_length"]) + 1
	elif kind == "RECOVERY":
		current["recovery_closing_steps"] = int(current["recovery_closing_steps"]) + 1
	else:
		current["reconfiguration_steps"] = int(current["reconfiguration_steps"]) + 1
	record_strategy(strategy)
	changed.emit()

func record_blocked_attempt(kind: String) -> void:
	if current.is_empty():
		return
	current["blocked_attempts"] = int(current["blocked_attempts"]) + 1
	var by_kind: Dictionary = current["blocked_by_kind"]
	by_kind[kind] = int(by_kind.get(kind, 0)) + 1
	changed.emit()

func record_conflict_wait() -> void:
	if current.is_empty():
		return
	current["conflict_waits"] = int(current["conflict_waits"]) + 1
	changed.emit()

func record_conflict_replan() -> void:
	if current.is_empty():
		return
	current["conflict_replans"] = int(current["conflict_replans"]) + 1
	changed.emit()

func record_replan(cause: String, from_strategy: String, to_strategy: String, time: float) -> void:
	if current.is_empty():
		return
	current["replans"] = int(current["replans"]) + 1
	var causes: Dictionary = current["replan_causes"]
	causes[cause] = int(causes.get(cause, 0)) + 1
	if cause == "sensor":
		current["sensor_replans"] = int(current["sensor_replans"]) + 1
	current["replan_log"].append({"cause": cause, "from": from_strategy, "to": to_strategy, "time": time})
	record_event("Replanning triggered by " + cause)

func finish_replan(to_strategy: String) -> void:
	if current.is_empty() or current["replan_log"].is_empty():
		return
	current["replan_log"].back()["to"] = to_strategy
	if to_strategy != "":
		record_strategy(to_strategy)
	changed.emit()

func record_failure(entry: Dictionary) -> void:
	if current.is_empty():
		return
	current["failure_count"] = int(current["failure_count"]) + 1
	current["active_motes"] = int(entry.get("active_after", current["active_motes"]))
	current["final_active_motes"] = current["active_motes"]
	current["failure_log"].append(entry.duplicate(true))
	record_event("Mote %d failed at %s" % [entry.get("mote_id", "?"), entry.get("cell", "?")])

func record_recovery(entry: Dictionary) -> void:
	if current.is_empty():
		return
	current["recovery_count"] = int(current["recovery_count"]) + 1
	current["active_motes"] = int(entry.get("active", current["active_motes"]))
	current["final_active_motes"] = current["active_motes"]
	current["recovery_log"].append(entry.duplicate(true))
	var outcome := str(entry.get("outcome", ""))
	var message := "Recovery completed"
	if outcome == "NAVIGATING" or outcome == "RECONFIGURING":
		message = "Recovery partially completed; mission continued"
	elif outcome == "STALLED":
		message = "Recovery failed; mission stalled"
	elif outcome == "NO_PATH":
		message = "Recovery failed; mission ended NO_PATH"
	current["last_recovery_status"] = message
	record_event(message)

func record_sensor_detection(reading: Dictionary) -> void:
	if current.is_empty() or current["first_sensor_detection"] != "":
		return
	var route: Dictionary = reading.get("route", {})
	if route.get("blocked", false):
		current["first_sensor_detection"] = "%s at %s" % [route.get("type", "obstacle"), route.get("cell", "?")]
		record_event("Sensor detected " + current["first_sensor_detection"])

func finish(result: String, mission_time: float, active_motes: int) -> void:
	if current.is_empty() or current.get("result", "") != "RUNNING":
		return
	current["result"] = result
	current["mission_time"] = mission_time
	current["final_active_motes"] = active_motes
	if result == "SUCCESS":
		record_event("Goal reached with degraded swarm" if int(current.get("failure_count", 0)) > 0 else "Goal reached")
	else:
		record_event("Mission ended: " + result)
	completed_runs.append(current.duplicate(true))
	if completed_runs.size() > 8:
		completed_runs.pop_front()
	changed.emit()

func cancel(reason: String, mission_time: float, active_motes: int) -> void:
	if is_running():
		finish(reason, mission_time, active_motes)

func display_record() -> Dictionary:
	if not current.is_empty() and current.get("run_id", 0) != 0:
		return current
	if not completed_runs.is_empty():
		return completed_runs.back()
	return {}

func record_pathfinder_comparison(comparison: Dictionary) -> void:
	# Comparison results are deliberately kept outside current mission records, so
	# experiments cannot overwrite normal mission metrics or dashboard values.
	pathfinder_comparisons.append(comparison.duplicate(true))

func start_overall_mission(scenario: String, swarm_count: int) -> void:
	overall_current = {
		"scenario": scenario,
		"swarm_count": swarm_count,
		"successful_swarms": 0,
		"failed_swarms": 0,
		"conflict_waits": 0,
		"swarm_conflict_replans": 0,
		"result": "RUNNING"
	}

func set_overall_result(result: String, successful_swarms: int, failed_swarms: int) -> void:
	if overall_current.is_empty():
		return
	overall_current["successful_swarms"] = successful_swarms
	overall_current["failed_swarms"] = failed_swarms
	overall_current["result"] = result

func record_overall_conflict_wait() -> void:
	if overall_current.is_empty():
		return
	overall_current["conflict_waits"] += 1

func record_overall_conflict_replan() -> void:
	if overall_current.is_empty():
		return
	overall_current["swarm_conflict_replans"] += 1

func finish_overall_mission(results: Array[String]) -> void:
	if overall_current.is_empty():
		return
	overall_current["successful_swarms"] = results.count("SUCCESS")
	overall_current["failed_swarms"] = results.size() - overall_current["successful_swarms"]
	overall_current["result"] = "SUCCESS" if overall_current["failed_swarms"] == 0 else "STALLED"
