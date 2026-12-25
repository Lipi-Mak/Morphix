extends Node2D

# One obstacle: a shape drawn over the grid cells it occupies. It is ONLY a drawing.
# Whether a cell is blocked is decided by World.blocked_cells (built from the
# footprints in footprints.gd), never by the shape, the drawing or a collider.
#
# Two kinds of obstacle use this script:
#   - single-cell obstacles (the default map, demo_shapes): the shape is drawn
#     inside ONE cell, with a small margin.
#   - multi-cell obstacles (demo_large_map): the shape is drawn over its whole
#     footprint. The drawing is always clipped to the footprint cells, so it can
#     never reach a cell that is not blocked, and a faint tint on every footprint
#     cell shows exactly which cells are blocked.

enum Shape { SQUARE, RECTANGLE, TRIANGLE, CIRCLE, QUADRILATERAL, L_SHAPE, IRREGULAR }

# The single-cell shapes below were designed on a 48 px cell. Other cell sizes
# scale every number by cell_size / DESIGN_CELL_SIZE.
const DESIGN_CELL_SIZE := 48.0

# Space kept free around every shape, as a part of a cell (4 px of a 48 px cell).
const MARGIN_RATIO := 4.0 / 48.0

# Fill and outline color of each shape. Cool, muted tones so the obstacles stay
# calm and cohesive, and none of them can be mistaken for the reserved colors
# (cyan and yellow Motes, violet route, green goal, red hazard, amber bridge).
const COLORS := {
    Shape.SQUARE: [Color("#3A465C"), Color("#6B7891")],
    Shape.RECTANGLE: [Color("#3D4C6B"), Color("#7088B3")],
    Shape.TRIANGLE: [Color("#33585F"), Color("#6BA5A8")],
    Shape.CIRCLE: [Color("#38567A"), Color("#78A6D4")],
    Shape.QUADRILATERAL: [Color("#55506E"), Color("#9A95C8")],
    Shape.L_SHAPE: [Color("#5A5562"), Color("#A29BAD")],
    Shape.IRREGULAR: [Color("#485B52"), Color("#8DAA9A")]
}
# A multi-cell circle is drawn this much smaller than its bounding box, so it fits
# inside the cells of a 5 x 5 disk (which has no corner cells).
const CIRCLE_FIT := 0.84
# A dynamic obstacle that has just appeared or moved is outlined in this color for a
# moment, so the change can be seen. Not used for anything else.
const FLASH_COLOR := Color("#E8F4FF")
const FLASH_SECONDS := 1.2
# How strongly the footprint cells are tinted under a multi-cell shape.
const TINT_ALPHA := 0.28
const SHADOW_COLOR := Color(0.01, 0.02, 0.05, 0.52)
const HIGHLIGHT_COLOR := Color(0.85, 0.94, 1.0, 0.18)

# Role palettes are presentation-only. The role comes from the validated scenario;
# it never changes the shape, footprint, or blocked-cell set.
const ROLE_COLORS := {
    "crate": [Color("#4B5368"), Color("#A5B3C9")],
    "pallet": [Color("#5A5149"), Color("#B59B7A")],
    "pillar": [Color("#465A70"), Color("#9EB9D0")],
    "gate": [Color("#514B68"), Color("#A99BCE")],
    "shelf": [Color("#4B5665"), Color("#9BAFC2")],
    "rubble": [Color("#4E5A58"), Color("#9EB4A8")],
    "debris": [Color("#55534F"), Color("#B2A997")],
    "barrier": [Color("#4C5368"), Color("#B0B8D0")]
}

# Which shape to draw. World sets it right after creating the obstacle.
var shape: Shape = Shape.SQUARE

# What the obstacle IS in the scenario ("shelf", "pillar", "rubble"...), for logs and
# tests. It only helps people read the map, it never changes blocking.
var role := ""

# A ghost is not an obstacle: it is only the fading outline left where a dynamic
# obstacle just disappeared. It has no collider, blocks nothing and removes itself.
var ghost := false

# Seconds of the change highlight still to show (0 = none).
var _flash_left := 0.0

# The cells this obstacle occupies, relative to its top-left cell (the node's
# position). One cell for a single-cell obstacle.
var footprint: Array[Vector2i] = [Vector2i.ZERO]

# Pixel size of one grid cell.
var cell_size := DESIGN_CELL_SIZE

# The shape of a multi-cell obstacle as polygons in pixels, built once in _ready.
var _outlines: Array[PackedVector2Array] = []

# World calls this right after creating the obstacle, before adding it to the tree.
func configure(p_shape: int, p_footprint: Array[Vector2i], p_cell_size: float) -> void:
    shape = p_shape as Shape
    footprint = p_footprint
    cell_size = p_cell_size

func _ready() -> void:
    _fit_leftover_collider()
    if is_multi_cell():
        _outlines = _build_outlines()
    set_process(false)
    queue_redraw()

# Outlines the obstacle for a moment: it has just appeared, moved or been removed.
func flash() -> void:
    _flash_left = FLASH_SECONDS
    set_process(true)
    queue_redraw()

func _process(delta: float) -> void:
    _flash_left = maxf(0.0, _flash_left - delta)
    if _flash_left == 0.0:
        set_process(false)
        if ghost:
            queue_free()
    queue_redraw()

func is_multi_cell() -> bool:
    return footprint.size() > 1

func _draw() -> void:
    if ghost:
        _draw_flash()
        return
    var colors: Array = _visual_colors()
    var fill: Color = colors[0]
    var border: Color = colors[1]

    _draw_shadow()

    if is_multi_cell():
        for cell in footprint:
            draw_rect(_cell_rect(cell), Color(fill, TINT_ALPHA), true)
        for outline in _outlines:
            draw_colored_polygon(outline, fill)
            var closed := outline.duplicate()
            closed.append(outline[0])
            draw_polyline(closed, border, maxf(2.0, cell_size / 20.0), true)
            draw_polyline(PackedVector2Array([outline[0], outline[1]]), HIGHLIGHT_COLOR, maxf(1.0, cell_size / 38.0), true)
        _draw_role_detail()
        _draw_flash()
        return

    var scale := cell_size / DESIGN_CELL_SIZE
    if shape == Shape.CIRCLE:
        var center := Vector2(cell_size, cell_size) / 2.0
        var radius := cell_size / 2.0 - MARGIN_RATIO * cell_size
        draw_circle(center, radius, fill)
        draw_arc(center, radius, 0.0, TAU, 48, border, 2.0 * scale, true)
        if role == "pillar" or role == "machine":
            draw_circle(center, radius * 0.18, Color(border, 0.28))
            draw_arc(center, radius * 0.58, -PI * 0.7, PI * 0.35, 18, Color(border, 0.34), maxf(1.0, scale), true)
        if _flash_left > 0.0:
            draw_arc(center, radius + 3.0, 0.0, TAU, 48, Color(FLASH_COLOR, _flash_left / FLASH_SECONDS), 3.0, true)
        return

    var corners := _single_cell_corners()
    draw_colored_polygon(corners, fill)
    var outline := corners.duplicate()
    outline.append(corners[0])
    draw_polyline(outline, border, 2.5 * scale, true)
    draw_line(corners[0], corners[1], HIGHLIGHT_COLOR, 1.2 * scale, true)
    if shape == Shape.SQUARE or shape == Shape.RECTANGLE:
        _draw_single_role_detail()
    if _flash_left > 0.0:
        for grown in Geometry2D.offset_polygon(corners, 3.0, Geometry2D.JOIN_ROUND):
            var ring := grown.duplicate()
            ring.append(grown[0])
            draw_polyline(ring, Color(FLASH_COLOR, _flash_left / FLASH_SECONDS), 3.0, true)

func _draw_shadow() -> void:
    var inset := maxf(3.0, cell_size * 0.08)
    for cell in footprint:
        var shadow := _cell_rect(cell).grow(-inset)
        shadow.position += Vector2(2.0, 3.0) * (cell_size / DESIGN_CELL_SIZE)
        draw_rect(shadow, SHADOW_COLOR, true)

func _visual_colors() -> Array:
    if ROLE_COLORS.has(role):
        return ROLE_COLORS[role]
    return COLORS[shape]

func _draw_single_role_detail() -> void:
    var u := cell_size / DESIGN_CELL_SIZE
    var rect := Rect2(Vector2(8.0, 8.0) * u, Vector2(32.0, 32.0) * u)
    var detail := Color(0.92, 0.97, 1.0, 0.22)
    var line := maxf(1.0, 1.2 * u)
    match role:
        "crate":
            draw_line(rect.position + Vector2(rect.size.x * 0.5, 0), rect.position + Vector2(rect.size.x * 0.5, rect.size.y), detail, line, true)
            draw_line(rect.position + Vector2(0, rect.size.y * 0.5), rect.position + Vector2(rect.size.x, rect.size.y * 0.5), detail, line, true)
        "pallet", "shelf", "platform":
            for i in 3:
                var y := rect.position.y + rect.size.y * (0.25 + 0.25 * i)
                draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y), detail, line, true)
        "barrier", "gate", "beam":
            draw_line(rect.position + Vector2(0, rect.size.y * 0.5), rect.position + Vector2(rect.size.x, rect.size.y * 0.5), detail, line * 1.3, true)
        "rubble", "debris", "wreckage", "chunk":
            draw_line(rect.position + Vector2(5, 8) * u, rect.position + Vector2(27, 27) * u, detail, line, true)
        _:
            return

func _draw_role_detail() -> void:
    var known_roles := ["crate", "pallet", "pillar", "machine", "barrier", "gate", "beam", "shelf", "platform", "rubble", "debris", "wreckage", "chunk"]
    if not known_roles.has(role):
        return
    var inset := maxf(5.0, cell_size * 0.16)
    var detail := Color(0.92, 0.97, 1.0, 0.16)
    var line := maxf(1.0, cell_size / 34.0)
    for cell in footprint:
        var rect := _cell_rect(cell).grow(-inset)
        match role:
            "crate":
                draw_line(Vector2(rect.get_center().x, rect.position.y), Vector2(rect.get_center().x, rect.end.y), detail, line, true)
                draw_line(Vector2(rect.position.x, rect.get_center().y), Vector2(rect.end.x, rect.get_center().y), detail, line, true)
            "pallet", "shelf", "platform":
                for i in 3:
                    var y := rect.position.y + rect.size.y * (0.25 + 0.25 * i)
                    draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y), detail, line, true)
            "barrier", "gate", "beam":
                draw_line(Vector2(rect.position.x, rect.get_center().y), Vector2(rect.end.x, rect.get_center().y), detail, line * 1.25, true)
            "pillar", "machine":
                draw_arc(rect.get_center(), rect.size.x * 0.22, 0.0, TAU, 16, detail, line, true)
            "rubble", "debris", "wreckage", "chunk":
                draw_line(rect.position + rect.size * 0.2, rect.position + rect.size * 0.8, detail, line, true)

# The change highlight of a multi-cell obstacle: its outline, grown a little.
func _draw_flash() -> void:
    if _flash_left <= 0.0:
        return
    var color := Color(FLASH_COLOR, _flash_left / FLASH_SECONDS)
    for outline in _outlines:
        for grown in Geometry2D.offset_polygon(outline, 3.0, Geometry2D.JOIN_ROUND):
            var ring := grown.duplicate()
            ring.append(grown[0])
            draw_polyline(ring, color, 3.0, true)

# The corners of a single-cell shape, in pixels, always inside the cell margin.
# Fixed numbers (designed on a 48 px cell), nothing random.
func _single_cell_corners() -> PackedVector2Array:
    var u := cell_size / DESIGN_CELL_SIZE
    var lo := 4.0 * u
    var hi := 44.0 * u
    var mid := 24.0 * u
    var points: PackedVector2Array
    match shape:
        Shape.RECTANGLE:
            # Wide and low, clearly not a square.
            points = PackedVector2Array([Vector2(lo, 12.0 * u), Vector2(hi, 12.0 * u), Vector2(hi, 36.0 * u), Vector2(lo, 36.0 * u)])
        Shape.TRIANGLE:
            # Pulled in a little more than the other shapes: the outline of a sharp
            # corner reaches about 2 px past the corner point.
            points = PackedVector2Array([Vector2(mid, 6.0 * u), Vector2(42.0 * u, 43.0 * u), Vector2(6.0 * u, 43.0 * u)])
        Shape.QUADRILATERAL:
            # A kite: four corners, no right angles at the sides.
            points = PackedVector2Array([Vector2(mid, 5.0 * u), Vector2(42.0 * u, 19.0 * u), Vector2(mid, hi), Vector2(6.0 * u, 19.0 * u)])
        _:
            # SQUARE (and anything that is not a single-cell shape)
            points = PackedVector2Array([Vector2(lo, lo), Vector2(hi, lo), Vector2(hi, hi), Vector2(lo, hi)])
    return points

# ---- Multi-cell drawing ----
# The drawn shape of a multi-cell obstacle is built in three steps:
#   1. The footprint as one polygon (all its cells merged).
#   2. For the smooth shapes (triangle, circle, kite) the ideal shape inside the
#      footprint's bounding box. Rectangles, L and irregular shapes are simply
#      the footprint itself.
#   3. The ideal shape is CLIPPED to the footprint, then shrunk by the margin.
# Step 3 is what guarantees the drawing stays inside the blocked cells.
func _build_outlines() -> Array[PackedVector2Array]:
    var footprint_polygon := _footprint_polygon()
    var ideal := _ideal_shape(footprint_polygon)
    var clipped: Array[PackedVector2Array] = [footprint_polygon]
    if not ideal.is_empty():
        clipped = _intersect(ideal, footprint_polygon)

    var result: Array[PackedVector2Array] = []
    var margin := MARGIN_RATIO * cell_size
    for polygon in clipped:
        # Shrinking a solid polygon gives solid polygons (a footprint has no holes).
        for inset in Geometry2D.offset_polygon(polygon, -margin, Geometry2D.JOIN_ROUND):
            result.append(inset)
    return result

# Every footprint cell merged into one polygon, in pixels.
func _footprint_polygon() -> PackedVector2Array:
    var merged: Array[PackedVector2Array] = []
    for cell in footprint:
        var rect := _cell_rect(cell)
        var square := PackedVector2Array([
            rect.position,
            rect.position + Vector2(rect.size.x, 0.0),
            rect.position + rect.size,
            rect.position + Vector2(0.0, rect.size.y)])
        if merged.is_empty():
            merged.append(square)
            continue
        var next: Array[PackedVector2Array] = []
        var combined := square
        for piece in merged:
            var union := Geometry2D.merge_polygons(combined, piece)
            if union.size() == 1:
                combined = union[0]
            else:
                next.append(piece)       # does not touch the new cell
        next.append(combined)
        merged = next
    # A connected footprint is one polygon. Keep the biggest if it is ever not.
    var best := merged[0]
    for piece in merged:
        if piece.size() > best.size():
            best = piece
    return best

# The ideal smooth shape inside the bounding box of the footprint, in pixels, or an
# empty polygon for the shapes that are the footprint itself.
func _ideal_shape(footprint_polygon: PackedVector2Array) -> PackedVector2Array:
    var box := Vector2i.ZERO
    for cell in footprint:
        box = Vector2i(maxi(box.x, cell.x + 1), maxi(box.y, cell.y + 1))
    var w := box.x * cell_size
    var h := box.y * cell_size

    match shape:
        Shape.TRIANGLE:
            # A right triangle: the three corners of the box whose corner cell is
            # occupied. The one corner whose cell is empty is cut off.
            var corners := [Vector2i(0, 0), Vector2i(box.x - 1, 0), Vector2i(box.x - 1, box.y - 1), Vector2i(0, box.y - 1)]
            var points := [Vector2(0, 0), Vector2(w, 0), Vector2(w, h), Vector2(0, h)]
            var kept := PackedVector2Array()
            for i in 4:
                if footprint.has(corners[i]):
                    kept.append(points[i])
            return kept if kept.size() == 3 else PackedVector2Array()
        Shape.CIRCLE:
            # The footprint of a disk drops the corner cells of the box, and a circle
            # as wide as the box would poke into them (clipping would then leave
            # notches). A circle of CIRCLE_FIT of the box width stays inside.
            var ring := PackedVector2Array()
            var steps := 64
            for i in steps:
                var angle := TAU * i / steps
                ring.append(Vector2(w, h) / 2.0 + Vector2(cos(angle) * w / 2.0, sin(angle) * h / 2.0) * CIRCLE_FIT)
            return ring
        Shape.QUADRILATERAL:
            return _kite(box, w, h)
        _:
            return PackedVector2Array()

# A kite pointing along the longer side of the box: the two tips at the ends, and
# the two shoulders at the middle of the widest band of cells, on both sides.
func _kite(box: Vector2i, w: float, h: float) -> PackedVector2Array:
    var vertical := box.y >= box.x
    var length := box.y if vertical else box.x
    # Cells per band along the long axis, to find the widest band(s).
    var counts: Array[int] = []
    counts.resize(length)
    counts.fill(0)
    for cell in footprint:
        counts[cell.y if vertical else cell.x] += 1
    var widest: int = counts.max()
    var first := -1
    var last := -1
    for i in length:
        if counts[i] == widest:
            if first < 0:
                first = i
            last = i
    var shoulder := (first + last + 1) / 2.0 * cell_size
    if vertical:
        return PackedVector2Array([Vector2(w / 2.0, 0.0), Vector2(w, shoulder), Vector2(w / 2.0, h), Vector2(0.0, shoulder)])
    return PackedVector2Array([Vector2(0.0, h / 2.0), Vector2(shoulder, 0.0), Vector2(w, h / 2.0), Vector2(shoulder, h)])

func _intersect(a: PackedVector2Array, b: PackedVector2Array) -> Array[PackedVector2Array]:
    var result: Array[PackedVector2Array] = []
    for polygon in Geometry2D.intersect_polygons(a, b):
        result.append(polygon)
    return result

func _cell_rect(cell: Vector2i) -> Rect2:
    return Rect2(Vector2(cell) * cell_size, Vector2(cell_size, cell_size))

# The collider from obstacle.tscn is a leftover: blocking is decided by the grid.
# A single-cell obstacle just keeps it the size of its cell. A multi-cell
# footprint (a staircase, a disk) cannot be matched by that one square, so the
# leftover is removed there rather than left wrong.
func _fit_leftover_collider() -> void:
    var body := get_node_or_null("CollisionBody")
    if body == null:
        return
    if is_multi_cell() or ghost:
        remove_child(body)
        body.queue_free()
        return
    var collider := body.get_node_or_null("CollisionShape2D")
    if collider != null:
        collider.position = Vector2(cell_size, cell_size) / 2.0
        var rectangle := RectangleShape2D.new()
        rectangle.size = Vector2(cell_size, cell_size)
        collider.shape = rectangle

static func shape_name(value: int) -> String:
    return Shape.keys()[value]
