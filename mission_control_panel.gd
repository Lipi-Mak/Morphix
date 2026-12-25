extends Panel

const UiTheme := preload("res://ui_theme.gd")
const ACTIVE_SWARM_COLORS := UiTheme.SWARM_COLORS

signal launch_requested(configuration)
signal active_swarm_changed(index)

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
var active_swarm_header: Label
var active_swarm_option: OptionButton
var swarm_count_header: Label
var count_spin: SpinBox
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
var _multi_swarm_size := 3
var _single_size_user_changed := false
var _syncing_size := false
var _destination_section: VBoxContainer
var _destination_rows: VBoxContainer
var _destination_values: Array[Vector2i] = []
var _destination_x: Array[SpinBox] = []
var _destination_y: Array[SpinBox] = []
var _destination_status: Array[Label] = []
var _configured_swarm_count := 1
var _active_swarm_index := 0
var _panel_column: VBoxContainer
var _scroll_content: VBoxContainer
var _formation_context := ""

func _ready() -> void:
    _build_ui()

func _build_ui() -> void:
    position = Vector2(24, 18)
    size = Vector2(360, 518)
    add_theme_stylebox_override("panel", UiTheme.panel_style())
    clip_contents = true
    custom_minimum_size = Vector2.ZERO
    var margin := MarginContainer.new()
    for side in ["left", "right", "top", "bottom"]:
        margin.add_theme_constant_override("margin_" + side, UiTheme.PANEL_PADDING)
    margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(margin)
    _panel_column = VBoxContainer.new()
    _panel_column.add_theme_constant_override("separation", UiTheme.SECTION_GAP)
    _panel_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _panel_column.size_flags_vertical = Control.SIZE_EXPAND_FILL
    margin.add_child(_panel_column)
    var scroll := ScrollContainer.new()
    scroll.custom_minimum_size = Vector2.ZERO
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    _panel_column.add_child(scroll)
    _scroll_content = VBoxContainer.new()
    _scroll_content.add_theme_constant_override("separation", UiTheme.ROW_GAP)
    _scroll_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.add_child(_scroll_content)
    var column := _scroll_content

    var title := Label.new()
    title.text = "MISSION CONTROL"
    title.add_theme_font_size_override("font_size", UiTheme.TITLE_SIZE)
    title.add_theme_color_override("font_color", UiTheme.CYAN)
    title.add_theme_constant_override("outline_size", 3)
    title.add_theme_color_override("font_outline_color", Color("#08111F"))
    column.add_child(title)
    var hint := Label.new()
    hint.text = "Configure a measured mission, then press SPACE to launch."
    hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    hint.add_theme_font_size_override("font_size", UiTheme.BODY_SIZE)
    hint.add_theme_color_override("font_color", UiTheme.MUTED_TEXT)
    # The application bar already identifies the panel; keeping this optional hint
    # out of the compact form leaves room for all mission controls at 1152x648.
    _add_header(column, "SCENARIO")
    scenario_option = OptionButton.new()
    for id in Config.SCENARIOS:
        scenario_option.add_item(SCENARIO_LABELS.get(id, id), scenario_option.item_count)
        scenario_option.set_item_metadata(scenario_option.item_count - 1, id)
    scenario_option.item_selected.connect(_on_scenario_selected)
    _style_control(scenario_option)
    column.add_child(scenario_option)

    _add_header(column, "SWARM")
    mode_option = OptionButton.new()
    mode_option.add_item("SINGLE SWARM")
    mode_option.add_item("MULTI-SWARM")
    mode_option.item_selected.connect(_on_mode_selected)
    _style_control(mode_option)
    mode_option.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    column.add_child(mode_option)
    active_swarm_header = _add_header(column, "ACTIVE SWARM")
    active_swarm_option = OptionButton.new()
    for identity in ["SWARM A  •  CYAN", "SWARM B  •  CORAL", "SWARM C  •  LAVENDER", "SWARM D  •  AMBER"]:
        active_swarm_option.add_item(identity)
    _style_control(active_swarm_option)
    active_swarm_option.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    active_swarm_option.item_selected.connect(_on_active_swarm_selected)
    active_swarm_header.visible = false
    active_swarm_option.visible = false
    column.add_child(active_swarm_option)
    swarm_count_header = _add_header(column, "SWARM COUNT")
    count_spin = SpinBox.new()
    count_spin.min_value = 2
    count_spin.max_value = 4
    count_spin.step = 1
    count_spin.value = 2
    count_spin.tooltip_text = ""
    _style_control(count_spin)
    count_spin.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    count_spin.custom_minimum_size.x = 0.0
    count_spin.visible = false
    swarm_count_header.visible = false
    column.add_child(count_spin)
    count_spin.value_changed.connect(_on_swarm_count_changed)
    _add_header(column, "MOTES PER SWARM")
    size_spin = SpinBox.new()
    size_spin.min_value = 2
    size_spin.max_value = 8
    size_spin.step = 1
    size_spin.value = 5
    size_spin.tooltip_text = ""
    _style_control(size_spin)
    size_spin.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    size_spin.custom_minimum_size.x = 0.0
    size_spin.value_changed.connect(_on_motes_per_swarm_changed)
    column.add_child(size_spin)
    size_helper = Label.new()
    size_helper.add_theme_font_size_override("font_size", UiTheme.HELPER_SIZE)
    size_helper.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    size_helper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    size_helper.add_theme_color_override("font_color", UiTheme.AMBER)
    size_helper.visible = false
    column.add_child(size_helper)
    formation_option = OptionButton.new()
    for formation in Config.FORMATIONS:
        formation_option.add_item(formation)
    _style_control(formation_option)
    column.add_child(formation_option)
    set_formation_context("baseline", false)

    _add_header(column, "NAVIGATION / SENSING")
    sensors_check = CheckButton.new()
    sensors_check.text = "Sensors enabled"
    sensors_check.button_pressed = true
    sensors_check.custom_minimum_size.y = UiTheme.CONTROL_HEIGHT
    sensors_check.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    column.add_child(sensors_check)
    var range_row := HBoxContainer.new()
    var range_text := Label.new()
    range_text.text = "Sensor range"
    range_text.add_theme_font_size_override("font_size", UiTheme.BODY_SIZE)
    range_text.add_theme_color_override("font_color", UiTheme.TEXT)
    range_row.add_child(range_text)
    range_spin = SpinBox.new()
    range_spin.min_value = 1
    range_spin.max_value = 8
    range_spin.value = 4
    range_spin.tooltip_text = ""
    _style_control(range_spin)
    range_row.add_child(range_spin)
    column.add_child(range_row)
    visualization_check = CheckButton.new()
    visualization_check.text = "Show sensor visualization"
    visualization_check.custom_minimum_size.y = UiTheme.CONTROL_HEIGHT
    visualization_check.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    column.add_child(visualization_check)

    _add_header(column, "MISSION LABEL / TARGET")
    label_edit = LineEdit.new()
    label_edit.placeholder_text = "Optional label, e.g. Warehouse test"
    _style_control(label_edit)
    column.add_child(label_edit)
    goal_label = Label.new()
    goal_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    goal_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    goal_label.add_theme_color_override("font_color", Color("#AFC4E5"))
    column.add_child(goal_label)
    _destination_section = VBoxContainer.new()
    _destination_section.add_theme_constant_override("separation", UiTheme.ROW_GAP)
    _destination_section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _destination_section.visible = false
    _destination_rows = VBoxContainer.new()
    _destination_rows.add_theme_constant_override("separation", UiTheme.ROW_GAP)
    _destination_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _destination_section.add_child(_destination_rows)
    column.add_child(_destination_section)

    error_label = Label.new()
    error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    error_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    error_label.add_theme_font_size_override("font_size", UiTheme.HELPER_SIZE)
    error_label.add_theme_color_override("font_color", UiTheme.ERROR)
    error_label.visible = false
    column.add_child(error_label)
    var launch := Button.new()
    launch.text = "VALIDATE / LAUNCH   [SPACE]"
    launch.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    launch.add_theme_color_override("font_color", UiTheme.CYAN)
    _style_control(launch)
    launch.pressed.connect(_on_launch_pressed)
    launch.custom_minimum_size.y = UiTheme.CONTROL_HEIGHT
    _panel_column.add_child(launch)
    var close_hint := Label.new()
    close_hint.text = "C  close panel   •   M  results dashboard"
    close_hint.add_theme_font_size_override("font_size", UiTheme.HELPER_SIZE)
    close_hint.add_theme_color_override("font_color", UiTheme.MUTED_TEXT)
    # Control hints are present in the bottom status strip; avoid duplicating them
    # inside the compact panel.
    _panel_column.add_child(close_hint)

func _add_header(parent: VBoxContainer, text: String) -> Label:
    var header := Label.new()
    header.text = text
    header.add_theme_font_size_override("font_size", UiTheme.SECTION_SIZE)
    header.add_theme_color_override("font_color", UiTheme.GOLD)
    header.add_theme_constant_override("outline_size", 3)
    header.add_theme_color_override("font_outline_color", Color("#08111F"))
    parent.add_child(header)
    return header

func _style_control(control: Control) -> void:
    control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    control.custom_minimum_size = Vector2(0.0, UiTheme.CONTROL_HEIGHT)
    control.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    var normal := UiTheme.control_style()
    var hover := normal.duplicate()
    hover.bg_color = UiTheme.CONTROL_HOVER
    hover.border_color = UiTheme.SWARM_COLORS[0]
    var pressed := normal.duplicate()
    pressed.bg_color = UiTheme.CONTROL_PRESSED
    control.add_theme_stylebox_override("normal", normal)
    control.add_theme_stylebox_override("hover", hover)
    control.add_theme_stylebox_override("pressed", pressed)

func set_goal(goal: Vector2i) -> void:
    goal_label.text = "VALIDATED SCENARIO GOAL   (%d, %d)" % [goal.x, goal.y]
    _destination_section.visible = false

func set_multi_goals(goals: Array[Vector2i], errors: Array[String] = []) -> void:
    goal_label.text = "ASSIGN DESTINATIONS   (one per active swarm)"
    _destination_section.visible = true
    if _destination_x.size() != _configured_swarm_count:
        _rebuild_destination_rows(_configured_swarm_count, goals)

func _rebuild_destination_rows(count: int, values: Array[Vector2i] = []) -> void:
    count = clampi(count, 0, ACTIVE_SWARM_COLORS.size())
    for child in _destination_rows.get_children():
        _destination_rows.remove_child(child)
        child.queue_free()
    _destination_x.clear()
    _destination_y.clear()
    _destination_status.clear()
    var next_values: Array[Vector2i] = []
    for index in count:
        var value := Vector2i(-1, -1)
        if index < _destination_values.size():
            value = _destination_values[index]
        if index < values.size() and values[index] != Vector2i(-1, -1):
            value = values[index]
        next_values.append(value)
        var header := Label.new()
        header.text = "DESTINATION %s" % char(65 + index)
        header.add_theme_font_size_override("font_size", UiTheme.SECTION_SIZE)
        header.add_theme_color_override("font_color", ACTIVE_SWARM_COLORS[index])
        _destination_rows.add_child(header)
        var x_label := Label.new()
        x_label.text = "Grid X"
        x_label.add_theme_font_size_override("font_size", UiTheme.HELPER_SIZE)
        _destination_rows.add_child(x_label)
        var x_spin := _destination_spin(value.x)
        _destination_x.append(x_spin)
        _destination_rows.add_child(x_spin)
        var y_label := Label.new()
        y_label.text = "Grid Y"
        y_label.add_theme_font_size_override("font_size", UiTheme.HELPER_SIZE)
        _destination_rows.add_child(y_label)
        var y_spin := _destination_spin(value.y)
        _destination_y.append(y_spin)
        _destination_rows.add_child(y_spin)
        var state := Label.new()
        state.text = "INVALID — assign a destination"
        state.add_theme_font_size_override("font_size", UiTheme.HELPER_SIZE)
        state.add_theme_color_override("font_color", UiTheme.ERROR)
        _destination_status.append(state)
        _destination_rows.add_child(state)
    _destination_values = next_values

func _destination_spin(value: int) -> SpinBox:
    var spin := SpinBox.new()
    spin.min_value = -1
    spin.max_value = 999
    spin.step = 1
    spin.value = value
    spin.tooltip_text = ""
    _style_control(spin)
    spin.add_theme_font_size_override("font_size", UiTheme.CONTROL_SIZE)
    spin.value_changed.connect(_on_destination_value_changed)
    return spin

func _on_destination_value_changed(_value: float) -> void:
    _sync_destination_values()

func _sync_destination_values() -> void:
    _destination_values.clear()
    for index in _destination_x.size():
        _destination_values.append(Vector2i(int(_destination_x[index].value), int(_destination_y[index].value)))

func destination_values() -> Array[Vector2i]:
    _sync_destination_values()
    var result: Array[Vector2i] = []
    result.append_array(_destination_values)
    return result

func set_destination_states(states: Array[String]) -> void:
    for index in _destination_status.size():
        var state := _destination_status[index]
        if index >= states.size():
            continue
        state.text = states[index]
        state.add_theme_color_override("font_color", Color("#4ADE80") if states[index] == "VALID" else UiTheme.ERROR)

func assign_destination(index: int, cell: Vector2i, world: Node) -> String:
    if mode_option.selected != 1:
        return ""
    if index < 0 or index >= _destination_x.size():
        return "Select an active swarm before assigning a destination."
    if not world.in_bounds(cell) or world.is_blocked(cell) or world.is_hazard(cell):
        return "Destination must be an unblocked, non-hazard grid cell."
    _destination_x[index].value = cell.x
    _destination_y[index].value = cell.y
    _sync_destination_values()
    return ""

func _on_mode_selected(index: int) -> void:
    set_formation_context(str(scenario_option.get_item_metadata(scenario_option.selected)), index == 1)
    if index == 1:
        _configured_swarm_count = clampi(int(count_spin.value), 2, ACTIVE_SWARM_COLORS.size())
        _single_swarm_size = int(size_spin.value)
        if _single_size_user_changed:
            _multi_swarm_size = _single_swarm_size
        count_spin.visible = true
        _syncing_size = true
        size_spin.value = _multi_swarm_size
        _syncing_size = false
        size_spin.visible = true
        size_spin.tooltip_text = ""
        _update_multi_helper()
        size_helper.visible = true
        set_active_swarm_options(_configured_swarm_count, _active_swarm_index)
        _rebuild_destination_rows(_configured_swarm_count, _destination_values)
    else:
        _configured_swarm_count = 1
        _active_swarm_index = 0
        count_spin.visible = false
        swarm_count_header.visible = false
        size_spin.visible = true
        _syncing_size = true
        size_spin.value = _single_swarm_size
        _syncing_size = false
        size_spin.tooltip_text = ""
        size_helper.visible = false
        set_active_swarm_options(0, 0)
        goal_label.text = "VALIDATED SCENARIO GOAL"
        _destination_section.visible = false

func _on_active_swarm_selected(index: int) -> void:
    if mode_option != null and mode_option.selected == 1:
        _active_swarm_index = clampi(index, 0, _configured_swarm_count - 1)
        active_swarm_changed.emit(index)

func _on_swarm_count_changed(value: float) -> void:
    if _syncing_size:
        return
    if mode_option != null and mode_option.selected == 1:
        _configured_swarm_count = clampi(int(value), 2, ACTIVE_SWARM_COLORS.size())
        _active_swarm_index = mini(_active_swarm_index, _configured_swarm_count - 1)
        _update_multi_helper()
        _rebuild_destination_rows(_configured_swarm_count, _destination_values)
        set_active_swarm_options(_configured_swarm_count, _active_swarm_index)

func _on_motes_per_swarm_changed(value: float) -> void:
    if _syncing_size:
        return
    if mode_option != null and mode_option.selected == 1:
        _multi_swarm_size = int(value)
        _update_multi_helper()
    else:
        _single_swarm_size = int(value)
        _single_size_user_changed = true

func _update_multi_helper() -> void:
    size_helper.text = "Multi-swarm: %d swarms, %d Motes per swarm." % [_configured_swarm_count, int(size_spin.value)]

func _on_scenario_selected(index: int) -> void:
    var id := str(scenario_option.get_item_metadata(index))
    var definition := Scenarios.definition(id)
    set_goal(definition.get("goal", Vector2i.ZERO))
    set_formation_context(id, mode_option.selected == 1)

func set_formation_context(scenario_id: String, multi_swarm: bool) -> void:
    if formation_option == null:
        return
    var context := scenario_id + (":MULTI" if multi_swarm else ":SINGLE")
    if context == _formation_context:
        return
    _formation_context = context
    var selected := formation_option.get_item_text(formation_option.selected) if formation_option.item_count > 0 else "AUTO"
    formation_option.clear()
    for formation in ["AUTO", "FLEXIBLE", "COMPACT"]:
        formation_option.add_item(formation)
    if scenario_id == "bridge" and not multi_swarm:
        formation_option.add_item("BRIDGE")
    var selected_index := formation_option.item_count - 1
    for index in formation_option.item_count:
        if formation_option.get_item_text(index) == selected:
            selected_index = index
            break
    if selected == "BRIDGE" and (scenario_id != "bridge" or multi_swarm):
        selected_index = 0
    formation_option.select(selected_index)

func read_configuration(world: Node):
    var result := Config.new()
    result.scenario = str(scenario_option.get_item_metadata(scenario_option.selected))
    result.swarm_mode = "MULTI" if mode_option.selected == 1 else "SINGLE"
    result.swarm_count = _configured_swarm_count if result.swarm_mode == "MULTI" else 1
    result.swarm_size = int(size_spin.value)
    result.formation_preference = formation_option.get_item_text(formation_option.selected)
    result.sensors_enabled = sensors_check.button_pressed
    result.sensor_range = int(range_spin.value)
    result.sensor_visualization = visualization_check.button_pressed
    result.label = label_edit.text.strip_edges()
    result.goal = Scenarios.definition(result.scenario, world.columns, world.rows).get("goal", world.goal_cell)
    result.destinations.clear()
    if result.swarm_mode == "MULTI":
        result.destinations.append_array(destination_values())
    return result

func select_scenario(id: String) -> void:
    for i in scenario_option.item_count:
        if str(scenario_option.get_item_metadata(i)) == id:
            scenario_option.select(i)
            return

func set_error(message: String) -> void:
    error_label.text = message
    error_label.visible = not message.is_empty()

func clear_error() -> void:
    error_label.text = ""
    error_label.visible = false

func set_active_swarm_options(count: int, active_index: int) -> void:
    var show_selector := mode_option != null and mode_option.selected == 1 and count >= 2
    if show_selector:
        _active_swarm_index = clampi(active_index, 0, count - 1)
    if swarm_count_header != null:
        swarm_count_header.visible = show_selector
    if active_swarm_header != null:
        active_swarm_header.visible = show_selector
    if active_swarm_option != null:
        active_swarm_option.visible = show_selector
        if show_selector:
            var selected_index := clampi(_active_swarm_index, 0, mini(count, active_swarm_option.item_count) - 1)
            active_swarm_option.select(selected_index)
            active_swarm_option.add_theme_color_override("font_color", ACTIVE_SWARM_COLORS[selected_index])

func active_swarm_index() -> int:
    return _active_swarm_index

func preferred_panel_size() -> Vector2:
    if _panel_column == null or _scroll_content == null:
        return Vector2(300.0, 180.0)
    var content_minimum := _scroll_content.get_combined_minimum_size()
    var footer_height := UiTheme.CONTROL_HEIGHT + UiTheme.HELPER_SIZE + UiTheme.SECTION_GAP * 2.0
    return Vector2(maxf(content_minimum.x, 280.0), content_minimum.y + footer_height + UiTheme.PANEL_PADDING * 2.0)

func _on_launch_pressed() -> void:
    launch_requested.emit(null)
