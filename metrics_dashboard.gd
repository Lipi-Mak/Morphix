extends CanvasLayer

# A compact read-only view of the measured experiment record. It never decides
# movement and only consumes the same Metrics object used by the Swarm.
const MetricsScript := preload("res://metrics.gd")

var swarm: Node
var world: Node
var coordinator: Node
var panel: PanelContainer
var status_badge: Label
var summary_label: Label
var events_label: Label

func _ready() -> void:
	swarm = get_parent().get_node("Swarm")
	world = get_parent().get_node("World")
	coordinator = get_parent().get_node_or_null("MultiSwarmCoordinator")
	_build_ui()
	visible = false

func _process(_delta: float) -> void:
	if visible:
		_refresh()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.physical_keycode == KEY_M and event.pressed and not event.echo:
		visible = not visible
		if visible:
			_refresh()
		get_viewport().set_input_as_handled()

func _build_ui() -> void:
	panel = PanelContainer.new()
	panel.position = Vector2(744, 12)
	panel.size = Vector2(396, 580)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.035, 0.055, 0.105, 0.96)
	style.border_color = Color(0.34, 0.52, 0.78, 0.95)
	style.set_border_width_all(2)
	style.set_corner_radius_all(14)
	style.shadow_color = Color(0, 0, 0, 0.35)
	style.shadow_size = 12
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 15)
	margin.add_theme_constant_override("margin_bottom", 15)
	panel.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)

	var title := Label.new()
	title.text = "MORPHIX  /  EXPERIMENT RESULTS"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color("#BDF7FF"))
	column.add_child(title)

	status_badge = Label.new()
	status_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_badge.add_theme_font_size_override("font_size", 14)
	status_badge.add_theme_constant_override("outline_size", 3)
	status_badge.add_theme_color_override("font_outline_color", Color("#08111F"))
	column.add_child(status_badge)

	var divider := HSeparator.new()
	divider.modulate = Color(0.3, 0.45, 0.65, 0.7)
	column.add_child(divider)

	summary_label = Label.new()
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary_label.add_theme_font_size_override("font_size", 13)
	summary_label.add_theme_color_override("font_color", Color("#E7F1FF"))
	column.add_child(summary_label)

	var event_header := Label.new()
	event_header.text = "EVENT LOG"
	event_header.add_theme_font_size_override("font_size", 12)
	event_header.add_theme_color_override("font_color", Color("#FFD166"))
	column.add_child(event_header)

	events_label = Label.new()
	events_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	events_label.add_theme_font_size_override("font_size", 11)
	events_label.add_theme_color_override("font_color", Color("#C9D8F0"))
	column.add_child(events_label)

	var hint := Label.new()
	hint.text = "M  close dashboard   •   values are measured from this run"
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", Color("#8EA4C7"))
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
	var lines: Array[String] = ["SCENARIO   MULTI-SWARM", "SWARMS     2 coordinated groups"]
	for group in coordinator.swarms:
		var record: Dictionary = group.metrics.display_record()
		lines.append("SWARM %s   %s  •  %d/%d active  •  path %d  •  replans %d  •  waits %d" % [
			group.swarm_id, record.get("result", group.state_name()), record.get("final_active_motes", group.motes.size()),
			record.get("initial_motes", group.motes.size()), record.get("path_length", 0), record.get("replans", 0),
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
