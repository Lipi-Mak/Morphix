extends PanelContainer

signal launch_requested(configuration)

const Config := preload("res://mission_config.gd")
const Scenarios := preload("res://scenarios.gd")
const SCENARIO_LABELS := {
	"baseline": "Baseline", "warehouse": "Warehouse", "debris": "Debris",
	"corridor": "Corridor", "bridge": "Bridge", "dynamic": "Dynamic",
	"surprise": "Surprise", "failure": "Failure", "shapes": "Shapes",
	"large": "Large map", "multi_swarm": "Multi-swarm"
}

var scenario_option: OptionButton
var mode_option: OptionButton
var size_spin: SpinBox
var size_helper: Label
var formation_option: OptionButton
var sensors_check: CheckButton
var range_spin: SpinBox
var visualization_check: CheckButton
var label_edit: LineEdit
var goal_label: Label
var error_label: Label
var _single_swarm_size := 5

func _ready() -> void:
	_build_ui()

func _build_ui() -> void:
	position = Vector2(24, 18)
	size = Vector2(360, 518)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.045, 0.09, 0.98)
	style.border_color = Color("#5B86B8")
	style.set_border_width_all(2)
	style.set_corner_radius_all(14)
	style.shadow_color = Color(0, 0, 0, 0.4)
	style.shadow_size = 12
	add_theme_stylebox_override("panel", style)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 15)
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 7)
	margin.add_child(column)

	var title := Label.new()
	title.text = "MORPHIX  /  MISSION CONTROL"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color("#BDF7FF"))
	column.add_child(title)
	var hint := Label.new()
	hint.text = "Configure a measured mission, then press SPACE to launch."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color("#AFC4E5"))
	column.add_child(hint)
	_add_header(column, "SCENARIO")
	scenario_option = OptionButton.new()
	for id in Config.SCENARIOS:
		scenario_option.add_item(SCENARIO_LABELS.get(id, id), scenario_option.item_count)
		scenario_option.set_item_metadata(scenario_option.item_count - 1, id)
	scenario_option.item_selected.connect(_on_scenario_selected)
	_style_control(scenario_option)
	column.add_child(scenario_option)

	_add_header(column, "SWARM")
	var mode_row := HBoxContainer.new()
	mode_option = OptionButton.new()
	mode_option.add_item("SINGLE SWARM")
	mode_option.add_item("MULTI-SWARM")
	mode_option.item_selected.connect(_on_mode_selected)
	_style_control(mode_option)
	mode_row.add_child(mode_option)
	size_spin = SpinBox.new()
	size_spin.min_value = 3
	size_spin.max_value = 8
	size_spin.step = 1
	size_spin.value = 5
	size_spin.tooltip_text = "Motes per swarm; multi-swarm uses 3."
	_style_control(size_spin)
	mode_row.add_child(size_spin)
	column.add_child(mode_row)
	size_helper = Label.new()
	size_helper.add_theme_font_size_override("font_size", 10)
	size_helper.add_theme_color_override("font_color", Color("#FFB86B"))
	size_helper.visible = false
	column.add_child(size_helper)
	formation_option = OptionButton.new()
	for formation in Config.FORMATIONS:
		formation_option.add_item(formation)
	_style_control(formation_option)
	column.add_child(formation_option)

	_add_header(column, "NAVIGATION / SENSING")
	sensors_check = CheckButton.new()
	sensors_check.text = "Sensors enabled"
	sensors_check.button_pressed = true
	column.add_child(sensors_check)
	var range_row := HBoxContainer.new()
	var range_text := Label.new()
	range_text.text = "Sensor range"
	range_row.add_child(range_text)
	range_spin = SpinBox.new()
	range_spin.min_value = 1
	range_spin.max_value = 8
	range_spin.value = 4
	_style_control(range_spin)
	range_row.add_child(range_spin)
	column.add_child(range_row)
	visualization_check = CheckButton.new()
	visualization_check.text = "Show sensor visualization"
	column.add_child(visualization_check)

	_add_header(column, "MISSION LABEL / TARGET")
	label_edit = LineEdit.new()
	label_edit.placeholder_text = "Optional label, e.g. Warehouse test"
	_style_control(label_edit)
	column.add_child(label_edit)
	goal_label = Label.new()
	goal_label.add_theme_color_override("font_color", Color("#AFC4E5"))
	column.add_child(goal_label)

	error_label = Label.new()
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.add_theme_color_override("font_color", Color("#FF8A8A"))
	column.add_child(error_label)
	var launch := Button.new()
	launch.text = "VALIDATE / LAUNCH   [SPACE]"
	launch.add_theme_color_override("font_color", Color("#BDF7FF"))
	_style_control(launch)
	launch.pressed.connect(_on_launch_pressed)
	column.add_child(launch)
	var close_hint := Label.new()
	close_hint.text = "C  close panel   •   M  results dashboard"
	close_hint.add_theme_font_size_override("font_size", 10)
	close_hint.add_theme_color_override("font_color", Color("#8EA4C7"))
	column.add_child(close_hint)

func _add_header(parent: VBoxContainer, text: String) -> void:
	var header := Label.new()
	header.text = text
	header.add_theme_font_size_override("font_size", 11)
	header.add_theme_color_override("font_color", Color("#FFD166"))
	header.add_theme_constant_override("outline_size", 3)
	header.add_theme_color_override("font_outline_color", Color("#08111F"))
	parent.add_child(header)

func _style_control(control: Control) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color("#15243B")
	normal.border_color = Color("#35547C")
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(6)
	normal.content_margin_left = 8
	normal.content_margin_right = 8
	var hover := normal.duplicate()
	hover.bg_color = Color("#1B3150")
	hover.border_color = Color("#59E1FF")
	var pressed := normal.duplicate()
	pressed.bg_color = Color("#263C60")
	control.add_theme_stylebox_override("normal", normal)
	control.add_theme_stylebox_override("hover", hover)
	control.add_theme_stylebox_override("pressed", pressed)

func set_goal(goal: Vector2i) -> void:
	goal_label.text = "VALIDATED SCENARIO GOAL   (%d, %d)" % [goal.x, goal.y]

func _on_mode_selected(index: int) -> void:
	if index == 1:
		_single_swarm_size = int(size_spin.value)
		size_spin.value = 3
		size_spin.visible = false
		size_spin.tooltip_text = "Multi-swarm uses exactly 3 Motes per swarm in Phase 17."
		size_helper.text = "Multi-swarm uses 3 Motes per swarm in this phase."
		size_helper.visible = true
	else:
		size_spin.visible = true
		size_spin.value = _single_swarm_size
		size_spin.tooltip_text = "Motes per swarm; multi-swarm uses 3."
		size_helper.visible = false

func _on_scenario_selected(index: int) -> void:
	var id := str(scenario_option.get_item_metadata(index))
	var definition := Scenarios.definition(id)
	set_goal(definition.get("goal", Vector2i.ZERO))

func read_configuration(world: Node):
	var result := Config.new()
	result.scenario = str(scenario_option.get_item_metadata(scenario_option.selected))
	result.swarm_mode = "MULTI" if mode_option.selected == 1 else "SINGLE"
	result.swarm_size = int(size_spin.value)
	result.formation_preference = formation_option.get_item_text(formation_option.selected)
	result.sensors_enabled = sensors_check.button_pressed
	result.sensor_range = int(range_spin.value)
	result.sensor_visualization = visualization_check.button_pressed
	result.label = label_edit.text.strip_edges()
	result.goal = Scenarios.definition(result.scenario, world.columns, world.rows).get("goal", world.goal_cell)
	return result

func select_scenario(id: String) -> void:
	for i in scenario_option.item_count:
		if str(scenario_option.get_item_metadata(i)) == id:
			scenario_option.select(i)
			return

func set_error(message: String) -> void:
	error_label.text = message

func clear_error() -> void:
	error_label.text = ""

func _on_launch_pressed() -> void:
	launch_requested.emit(null)
