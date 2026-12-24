extends RefCounted

# A requested mission, kept separate from measured mission results.

const Config := preload("res://mission_config.gd")

const Scenarios := preload("res://scenarios.gd")

const SCENARIOS: Array[String] = ["baseline", "warehouse", "debris", "corridor", "bridge", "dynamic", "surprise", "failure", "shapes", "large", "multi_swarm"]
const FORMATIONS: Array[String] = ["AUTO", "FLEXIBLE", "COMPACT", "BRIDGE"]

var label := ""
var scenario := "baseline"
var swarm_mode := "SINGLE"
var swarm_size := 5
var formation_preference := "AUTO"
var sensors_enabled := true
var sensor_range := 4
var sensor_visualization := false
var goal := Vector2i.ZERO
var algorithm_mode := "BFS"

func copy():
	var result = Config.new()
	result.label = label
	result.scenario = scenario
	result.swarm_mode = swarm_mode
	result.swarm_size = swarm_size
	result.formation_preference = formation_preference
	result.sensors_enabled = sensors_enabled
	result.sensor_range = sensor_range
	result.sensor_visualization = sensor_visualization
	result.goal = goal
	result.algorithm_mode = algorithm_mode
	return result

func validate(world: Node) -> Array[String]:
	var errors: Array[String] = []
	if not SCENARIOS.has(scenario):
		errors.append("Choose a known Morphix scenario.")
		return errors
	if swarm_mode not in ["SINGLE", "MULTI"]:
		errors.append("Swarm mode must be SINGLE or MULTI.")
	if scenario == "multi_swarm" and swarm_mode != "MULTI":
		errors.append("MULTI-SWARM requires MULTI mode.")
	if scenario != "multi_swarm" and swarm_mode == "MULTI":
		errors.append("MULTI mode is only available in the multi_swarm scenario.")
	if swarm_size < 3 or swarm_size > 8:
		errors.append("Swarm size must be between 3 and 8 Motes.")
	if scenario == "multi_swarm" and swarm_size != 3:
		errors.append("The two-swarm demonstration uses exactly 3 Motes per swarm.")
	if not FORMATIONS.has(formation_preference):
		errors.append("Choose AUTO, FLEXIBLE, COMPACT, or BRIDGE.")
	if formation_preference == "BRIDGE" and scenario != "bridge":
		errors.append("BRIDGE formation is supported only by the Bridge scenario.")
	if sensor_range < 1 or sensor_range > 8:
		errors.append("Sensor range must be between 1 and 8 cells.")
	if label.length() > 48:
		errors.append("Mission label must be 48 characters or fewer.")
	var expected_goal: Vector2i = world.goal_cell
	if scenario != world.scenario:
		expected_goal = Scenarios.definition(scenario, world.columns, world.rows).get("goal", expected_goal)
	if goal != expected_goal:
		errors.append("Mission target must remain the selected scenario's validated goal.")
	if not world.in_bounds(goal) and scenario == world.scenario:
		errors.append("The scenario goal is outside the grid.")
	elif scenario == world.scenario and world.is_blocked(goal):
		errors.append("The scenario goal is blocked.")
	elif scenario == world.scenario and world.is_hazard(goal) and scenario != "bridge":
		errors.append("The scenario goal is a hazard and is unsupported here.")
	return errors

func as_dictionary() -> Dictionary:
	return {
		"mission_label": label,
		"scenario": scenario,
		"swarm_mode": swarm_mode,
		"swarm_size": swarm_size,
		"formation_preference": formation_preference,
		"goal": goal,
		"sensors_enabled": sensors_enabled,
		"sensor_range": sensor_range,
		"sensor_visualization": sensor_visualization,
		"algorithm_mode": algorithm_mode
	}
