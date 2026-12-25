extends ColorRect

const PLAYFIELD_TOP := 56.0
const PLAYFIELD_BOTTOM_MARGIN := 40.0
const MINOR := Color("#263A58")
const MAJOR := Color("#456185")
const MAJOR_INTERVAL := 4

var _map_origin := Vector2.ZERO
var _cell_spacing := 36.0

func _ready() -> void:
    queue_redraw()

func set_playfield_transform(origin: Vector2, visual_scale: float, logical_cell_size: float) -> void:
    # The full-screen lattice and the logical Grid share this exact transform.
    # The logical Grid draws the central map markers and stronger lines; this
    # renderer extends the same lattice through the surrounding playable area.
    _map_origin = origin
    _cell_spacing = logical_cell_size * visual_scale
    queue_redraw()

func _draw() -> void:
    if _cell_spacing <= 0.0:
        return
    var playfield := Rect2(
        0.0,
        PLAYFIELD_TOP,
        size.x,
        maxf(0.0, size.y - PLAYFIELD_TOP - PLAYFIELD_BOTTOM_MARGIN))
    if playfield.size.x <= 0.0 or playfield.size.y <= 0.0:
        return

    var first_x := int(floor((playfield.position.x - _map_origin.x) / _cell_spacing))
    var last_x := int(ceil((playfield.end.x - _map_origin.x) / _cell_spacing))
    for index in range(first_x, last_x + 1):
        var x := _map_origin.x + float(index) * _cell_spacing
        var color := MAJOR if index % MAJOR_INTERVAL == 0 else MINOR
        var width := 1.5 if index % MAJOR_INTERVAL == 0 else 1.0
        draw_line(Vector2(x, playfield.position.y), Vector2(x, playfield.end.y), color, width, true)

    var first_y := int(floor((playfield.position.y - _map_origin.y) / _cell_spacing))
    var last_y := int(ceil((playfield.end.y - _map_origin.y) / _cell_spacing))
    for index in range(first_y, last_y + 1):
        var y := _map_origin.y + float(index) * _cell_spacing
        var color := MAJOR if index % MAJOR_INTERVAL == 0 else MINOR
        var width := 1.5 if index % MAJOR_INTERVAL == 0 else 1.0
        draw_line(Vector2(playfield.position.x, y), Vector2(playfield.end.x, y), color, width, true)
