extends Node2D

const Config := preload("res://mission_config.gd")
const PanelScript := preload("res://mission_control_panel.gd")

@onready var world: Node2D = $"../World"
@onready var primary: Node2D = $"../Swarm"
@onready var coordinator: Node = $"../MultiSwarmCoordinator"

var canvas: CanvasLayer
var panel: PanelContainer
var current_configuration
var _suppress_navigation := false

func _ready() -> void:
	canvas = CanvasLayer.new()
	canvas.layer = 20
	add_child(canvas)
	panel = PanelScript.new()
	canvas.add_child(panel)
	panel.visible = false
	panel.launch_requested.connect(_launch_from_button)
	current_configuration = Config.new()
	panel.set_goal(world.goal_cell)

func _physics_process(_delta: float) -> void:
	_suppress_navigation = false
	if Input.is_action_just_pressed("reset"):
		current_configuration = Config.new()
		panel.clear_error()
		if not coordinator.active:
			primary.clear_mission_configuration()
	if Input.is_action_just_pressed("navigate") and panel.visible:
		var configuration = panel.read_configuration(world)
		var errors: Array[String] = configuration.validate(world)
		if errors.is_empty():
			_suppress_navigation = true
			_launch_configuration(configuration)
		else:
			_suppress_navigation = true
			panel.set_error("MISSION NOT LAUNCHED\n• " + "\n• ".join(errors))

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.physical_keycode == KEY_C and event.pressed and not event.echo:
		panel.visible = not panel.visible
		if panel.visible:
			panel.clear_error()
			panel.set_goal(world.scenario_definition.get("goal", world.goal_cell))
		get_viewport().set_input_as_handled()

func navigation_suppressed() -> bool:
	return _suppress_navigation

func _launch_from_button(_unused) -> void:
	var configuration = panel.read_configuration(world)
	var errors: Array[String] = configuration.validate(world)
	if not errors.is_empty():
		panel.set_error("MISSION NOT LAUNCHED\n• " + "\n• ".join(errors))
		return
	_launch_configuration(configuration)

func _launch_configuration(configuration) -> void:
	await _apply_configuration(configuration)
	panel.visible = false
	# A button launch has no Space event to drive the existing swarm input path;
	# a Space launch is also started here after the old input event is suppressed.
	if coordinator.active:
		for swarm in coordinator.swarms:
			swarm.request_navigation()
	else:
		primary.request_navigation()

func _apply_configuration(configuration) -> void:
	current_configuration = configuration.copy()
	world.scenario = configuration.scenario
	await get_tree().process_frame
	if configuration.swarm_mode == "MULTI":
		coordinator.apply_mission_configuration(configuration)
	else:
		primary.apply_mission_configuration(configuration.as_dictionary())
	panel.set_goal(world.scenario_definition.get("goal", world.goal_cell))
