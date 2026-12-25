extends CanvasLayer

# A compact read-only view of the measured experiment record. It never decides
# movement and only consumes the same Metrics object used by the Swarm.
const MetricsScript := preload("res://metrics.gd")
const UiTheme := preload("res://ui_theme.gd")

var swarm: Node
var world: Node
var coordinator: Node
var panel: Panel
var status_badge: Label
var summary_label: Label
var events_label: Label
var _content_column: VBoxContainer

func _ready() -> void:
    layer = 30
    swarm = get_parent().get_node("SimulationRoot/Swarm")
    world = get_parent().get_node("SimulationRoot/World")
    coordinator = get_parent().get_node_or_null("SimulationRoot/MultiSwarmCoordinator")
    _build_ui()
    visible = false

func _process(_delta: float) -> void:
    if visible:
        _refresh()

func set_panel_layout(panel_position: Vector2, panel_size: Vector2) -> void:
    if panel != null:
        panel.position = panel_position
        var actual := Vector2(get_viewport().size)
        var base := Vector2(
            float(ProjectSettings.get_setting("display/window/size/viewport_width", 1440)),
            float(ProjectSettings.get_setting("display/window/size/viewport_height", 900)))
        var viewport := base if actual.x > base.x * 1.5 else actual
        var available := Vector2(
            maxf(120.0, viewport.x - panel_position.x - 16.0),
            maxf(120.0, viewport.y - panel_position.y - 32.0 - 8.0))
        var preferred := preferred_panel_size()
        panel.size = Vector2(minf(panel_size.x, available.x), minf(maxf(preferred.y, 120.0), available.y))

func is_panel_open() -> bool:
    return visible

func close_panel() -> void:
    visible = false

func preferred_panel_size() -> Vector2:
    if panel == null or panel.get_child_count() == 0:
        return Vector2(300.0, 180.0)
    if _content_column == null:
        return Vector2(300.0, 180.0)
    return _content_column.get_combined_minimum_size() + Vector2(UiTheme.PANEL_PADDING * 2.0, UiTheme.PANEL_PADDING * 2.0)

func mark_invalid_configuration(message: String) -> void:
    visible = true
    status_badge.text = "INVALID CONFIGURATION"
    status_badge.add_theme_color_override("font_color", Color("#FF8A8A"))
    summary_label.text = message
    events_label.text = "• Launch blocked before route execution"

func contains_screen_point(point: Vector2) -> bool:
    return panel != null and visible and panel.get_global_rect().has_point(point)

func toggle_panel() -> void:
    visible = not visible
    if visible:
        _refresh()

func _build_ui() -> void:
    panel = Panel.new()
    panel.position = Vector2(744, 12)
    panel.size = Vector2(396, 580)
    panel.custom_minimum_size = Vector2.ZERO
    panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
    panel.clip_contents = true
    panel.add_theme_stylebox_override("panel", UiTheme.panel_style())
    add_child(panel)

    var margin := MarginContainer.new()
    margin.add_theme_constant_override("margin_left", UiTheme.PANEL_PADDING)
    margin.add_theme_constant_override("margin_right", UiTheme.PANEL_PADDING)
    margin.add_theme_constant_override("margin_top", UiTheme.PANEL_PADDING)
    margin.add_theme_constant_override("margin_bottom", UiTheme.PANEL_PADDING)
    margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    margin.custom_minimum_size = Vector2.ZERO
    margin.clip_contents = true
    margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    panel.add_child(margin)
    var scroll := ScrollContainer.new()
    scroll.custom_minimum_size = Vector2.ZERO
    scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    margin.add_child(scroll)
    _content_column = VBoxContainer.new()
    _content_column.add_theme_constant_override("separation", UiTheme.ROW_GAP)
    _content_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _content_column.custom_minimum_size = Vector2.ZERO
    scroll.add_child(_content_column)
    var column := _content_column

    var title := Label.new()
    title.text = "EXPERIMENT RESULTS"
    title.add_theme_font_size_override("font_size", UiTheme.TITLE_SIZE)
    title.add_theme_color_override("font_color", UiTheme.CYAN)
    title.add_theme_constant_override("outline_size", 3)
    title.add_theme_color_override("font_outline_color", Color("#08111F"))
    column.add_child(title)

    status_badge = Label.new()
    status_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    status_badge.add_theme_font_size_override("font_size", UiTheme.STATUS_SIZE)
    status_badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    status_badge.custom_minimum_size.x = 0.0
    status_badge.add_theme_constant_override("outline_size", 3)
    status_badge.add_theme_color_override("font_outline_color", Color("#08111F"))
    column.add_child(status_badge)

    var divider := HSeparator.new()
    divider.modulate = Color(0.3, 0.45, 0.65, 0.7)
    column.add_child(divider)

    summary_label = Label.new()
    summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    summary_label.add_theme_font_size_override("font_size", UiTheme.BODY_SIZE)
    summary_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    summary_label.custom_minimum_size.x = 0.0
    summary_label.add_theme_color_override("font_color", Color("#E7F1FF"))
    column.add_child(summary_label)

    var event_header := Label.new()
    event_header.text = "EVENT LOG"
    event_header.add_theme_font_size_override("font_size", UiTheme.SECTION_SIZE)
    event_header.add_theme_color_override("font_color", UiTheme.GOLD)
    column.add_child(event_header)

    events_label = Label.new()
    events_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    events_label.add_theme_font_size_override("font_size", UiTheme.BODY_SIZE)
    events_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    events_label.custom_minimum_size.x = 0.0
    events_label.add_theme_color_override("font_color", Color("#C9D8F0"))
    column.add_child(events_label)

    var hint := Label.new()
    hint.text = "M  close dashboard   •   values are measured from this run"
    hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    hint.custom_minimum_size.x = 0.0
    hint.add_theme_font_size_override("font_size", UiTheme.HELPER_SIZE)
    hint.add_theme_color_override("font_color", UiTheme.MUTED_TEXT)
    column.add_child(hint)

func _refresh() -> void:
    if coordinator != null and coordinator.active:
        _refresh_multi()
        return
    if swarm == null or not is_instance_valid(swarm) or not (swarm.metrics is MetricsScript):
        return
    var record: Dictionary = swarm.metrics.display_record()
    if record.is_empty():
        status_badge.text = "NO MISSION YET"
        status_badge.add_theme_color_override("font_color", Color("#8EA4C7"))
        summary_label.text = "Press SPACE to start a measured mission."
        events_label.text = ""
        return

    var result: String = record.get("result", "RUNNING")
    status_badge.text = ("RUN %d  •  %s" % [record.get("run_id", 0), result])
    var badge_color := Color("#FFD166")
    if result == "SUCCESS":
        badge_color = Color("#4ADE80")
    elif result == "NO_PATH" or result == "STALLED" or result == "CANCELLED":
        badge_color = Color("#FF8A8A")
    status_badge.add_theme_color_override("font_color", badge_color)

    var title: String = record.get("scenario_title", "")
    var scenario: String = record.get("scenario", "")
    var configuration: Dictionary = record.get("mission_configuration", {})
    var strategies: Array = record.get("strategies", [])
    var strategy_text := "—" if strategies.is_empty() else " → ".join(strategies)
    var explored_by: Dictionary = record.get("explored_by_strategy", {})
    var causes: Dictionary = record.get("replan_causes", {})
    summary_label.text = "MISSION     %s\nSCENARIO   %s%s\nSWARM      %d initial  •  %d active  •  %d final\nSTRATEGY   %s\nTIME       %.2f s (simulation clock)\nPATH       %d committed navigation steps\nEXPLORED   %d cells  [F %d  C %d  B %d]\nREPLANS    %d  (%s)\nBLOCKED    %d logical movement attempts\nFAILURES   %d Mote(s)  •  RECOVERIES %d\nSENSORS    %d replans  •  range %d\nFORMATION  %s" % [
        configuration.get("mission_label", "(unnamed)"),
        title if title != "" else scenario,
        ("  (" + scenario + ")") if title != "" and scenario != "" else "",
        record.get("initial_motes", 0), record.get("active_motes", 0), record.get("final_active_motes", 0),
        strategy_text, float(record.get("mission_time", 0.0)), record.get("path_length", 0),
        record.get("cells_explored", 0), explored_by.get("FLEXIBLE", 0), explored_by.get("COMPACT", 0), explored_by.get("BRIDGE", 0),
        record.get("replans", 0), _causes_text(causes), record.get("blocked_attempts", 0),
        record.get("failure_count", 0), record.get("recovery_count", 0), record.get("sensor_replans", 0), record.get("sensor_range", 0),
        " → ".join(record.get("formation_changes", [])) if not record.get("formation_changes", []).is_empty() else "—"]
    var recovery_status: String = record.get("last_recovery_status", "")
    if recovery_status != "":
        summary_label.text += "\nRECOVERY   " + recovery_status

    var events: Array = record.get("events", [])
    var event_lines: Array[String] = []
    for event in events.slice(maxi(0, events.size() - 8), events.size()):
        event_lines.append("• " + str(event))
    events_label.text = "\n".join(event_lines)

func _refresh_multi() -> void:
    var overall: Dictionary = coordinator.overall_metrics.overall_current
    var lines: Array[String] = ["SCENARIO   MULTI-SWARM", "SWARMS     %d coordinated groups" % coordinator.swarms.size()]
    for group in coordinator.swarms:
        var record: Dictionary = group.metrics.display_record()
        var has_goal: bool = group.configured_goal_cell != Vector2i(-1, -1)
        var goal_text: String = "(%d,%d)" % [group.configured_goal_cell.x, group.configured_goal_cell.y] if has_goal else "INVALID CONFIGURATION"
        var state_text := str(group.state_name())
        var launched: bool = coordinator.launched_swarm_ids.has(str(group.swarm_id))
        var result_text := "INVALID CONFIGURATION"
        var route_text := "NOT VALIDATED"
        if has_goal:
            if state_text == "SUCCESS":
                result_text = "SUCCESS"
                route_text = "COMPLETE"
            elif state_text == "NO_PATH":
                result_text = "NO_PATH"
                route_text = "UNREACHABLE"
            elif state_text == "STALLED":
                result_text = "STALLED"
                route_text = "BLOCKED"
            elif launched:
                result_text = "RUNNING"
                route_text = "ROUTE ACTIVE"
            else:
                result_text = "NOT LAUNCHED"
                route_text = "VALIDATED"
        lines.append("SWARM %s   GOAL %s   %s  •  route %s  •  %d/%d active  •  path %d  •  replans %d  •  waits %d" % [
            group.swarm_id, goal_text, result_text, route_text,
            record.get("final_active_motes", group.motes.size()), record.get("initial_motes", group.motes.size()), record.get("path_length", 0), record.get("replans", 0),
            record.get("conflict_waits", 0)])
    lines.append("OVERALL    %s  •  %d/%d successful  •  conflict waits %d  •  conflict replans %d" % [
        overall.get("result", "RUNNING"), overall.get("successful_swarms", 0), overall.get("swarm_count", 2),
        overall.get("conflict_waits", 0), overall.get("swarm_conflict_replans", 0)])
    summary_label.text = "\n".join(lines)
    status_badge.text = "MULTI-SWARM  •  " + str(overall.get("result", "RUNNING"))
    status_badge.add_theme_color_override("font_color", Color("#FFD166") if overall.get("result", "RUNNING") == "RUNNING" else Color("#4ADE80"))
    events_label.text = "• Coordinator reserves current and pending Mote cells\n• BFS navigation remains independent per swarm"

func _causes_text(causes: Dictionary) -> String:
    if causes.is_empty():
        return "none"
    var parts: Array[String] = []
    for key in ["dynamic", "sensor", "failure", "layout"]:
        if causes.has(key):
            parts.append("%s %d" % [key, causes[key]])
    return ", ".join(parts) if not parts.is_empty() else "recorded"
