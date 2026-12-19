extends RefCounted

# Footprints: WHICH GRID CELLS an obstacle occupies. This is navigation data only.
# Nothing here draws anything: obstacle.gd draws a shape over the cells listed
# here, and World.blocked_cells is built from them. A footprint is the logical
# source of truth, the drawing follows it and never the other way round.
#
# A footprint is a list of cells relative to the top-left corner of its bounding
# box, so (0, 0) is always the top-left cell of the box. Add the obstacle's
# position (World cell of that corner) to place it on the map. Every list is
# sorted row by row so the result never depends on how it was built (no
# randomness anywhere).
#
# Shapes:
#   SQUARE, RECTANGLE   a full n x n or w x h block of cells
#   TRIANGLE            a right triangle drawn as a staircase of cells (n x n)
#   CIRCLE              a disk: the cells whose centers lie inside a circle (n x n)
#   QUADRILATERAL       a kite, 4 x 6 cells
#   L_SHAPE             an L, 3 x 3 cells
#   IRREGULAR           a lumpy connected blob, 5 x 5 cells
# `size` is the size BEFORE rotating. The default Vector2i.ONE means ONE cell,
# which is what the single-cell obstacles of the default map and of demo_shapes
# use (the shape is then only how that one cell is drawn). The shapes with a
# fixed mask (kite, L, irregular) only accept their own size. `rotation` turns
# the footprint by that many quarter turns (clockwise).

const ObstacleScript := preload("res://obstacle.gd")
const Shape := ObstacleScript.Shape

# '#' is an occupied cell, '.' is empty. Hand-made masks, one string per row.
const L_MASK: Array[String] = [
    "#..",
    "#..",
    "###"
]
# A kite: narrow tip, wide shoulders, long tail.
const KITE_MASK: Array[String] = [
    ".##.",
    "####",
    "####",
    "####",
    ".##.",
    ".##."
]
const IRREGULAR_MASK: Array[String] = [
    ".##..",
    "####.",
    "#####",
    ".####",
    "..##."
]

# The cells of a footprint (relative, sorted). Empty if the request makes no sense
# (a size that does not fit the shape, or an L with size 1).
static func cells(shape: int, size: Vector2i = Vector2i.ONE, rotation: int = 0) -> Array[Vector2i]:
    var found: Array[Vector2i] = []
    if size.x < 1 or size.y < 1:
        return found

    if size == Vector2i.ONE and shape != Shape.L_SHAPE and shape != Shape.IRREGULAR:
        # One cell, whatever the shape: the shape is only how it is drawn.
        found.append(Vector2i.ZERO)
        return found

    match shape:
        Shape.SQUARE:
            if size.x != size.y:
                return found
            found = _block(size.x, size.y)
        Shape.RECTANGLE:
            found = _block(size.x, size.y)
        Shape.TRIANGLE:
            if size.x != size.y:
                return found
            found = _staircase(size.x)
        Shape.CIRCLE:
            if size.x != size.y:
                return found
            found = _disk(size.x)
        Shape.QUADRILATERAL:
            if size != mask_size(KITE_MASK):
                return found
            found = _from_mask(KITE_MASK)
        Shape.L_SHAPE:
            if size != mask_size(L_MASK):
                return found
            found = _from_mask(L_MASK)
        Shape.IRREGULAR:
            if size != mask_size(IRREGULAR_MASK):
                return found
            found = _from_mask(IRREGULAR_MASK)
        _:
            return found

    return _sorted(_rotated(found, rotation))

# The size of a hand-made mask, in cells.
static func mask_size(mask: Array[String]) -> Vector2i:
    return Vector2i(mask[0].length(), mask.size())

# The width and height of the bounding box of a list of cells.
static func bounding_size(footprint: Array[Vector2i]) -> Vector2i:
    var biggest := Vector2i.ZERO
    for cell in footprint:
        biggest = Vector2i(maxi(biggest.x, cell.x + 1), maxi(biggest.y, cell.y + 1))
    return biggest

# True if every cell can be reached from every other through shared edges (no
# diagonal-only links), so the footprint is one solid piece.
static func is_one_piece(footprint: Array[Vector2i]) -> bool:
    if footprint.is_empty():
        return false
    var seen := {footprint[0]: true}
    var queue: Array[Vector2i] = [footprint[0]]
    var head := 0
    while head < queue.size():
        var cell := queue[head]
        head += 1
        for step in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
            var neighbor: Vector2i = cell + step
            if footprint.has(neighbor) and not seen.has(neighbor):
                seen[neighbor] = true
                queue.append(neighbor)
    return seen.size() == footprint.size()

# The footprint moved to a map position: each relative cell plus the position of
# the bounding box's top-left cell.
static func placed(footprint: Array[Vector2i], origin: Vector2i) -> Array[Vector2i]:
    var result: Array[Vector2i] = []
    for cell in footprint:
        result.append(cell + origin)
    return result

# A short picture of a footprint, for logs and tests.
static func to_text(footprint: Array[Vector2i]) -> String:
    var box := bounding_size(footprint)
    var lines: Array[String] = []
    for y in box.y:
        var line := ""
        for x in box.x:
            line += "#" if footprint.has(Vector2i(x, y)) else "."
        lines.append(line)
    return "\n".join(lines)

# ---- builders ----

static func _block(width: int, height: int) -> Array[Vector2i]:
    var block: Array[Vector2i] = []
    for y in height:
        for x in width:
            block.append(Vector2i(x, y))
    return block

# A right triangle with its right angle at the bottom-left: row y has y + 1 cells.
# The diagonal cells are half covered by the drawn triangle, the rest fully.
static func _staircase(n: int) -> Array[Vector2i]:
    var stairs: Array[Vector2i] = []
    for y in n:
        for x in y + 1:
            stairs.append(Vector2i(x, y))
    return stairs

# A disk: every cell whose center is within n / 2 of the middle of the n x n box.
# Compared as squares of doubled distances, so only integers are used and the
# result is exact: (2x + 1 - n)^2 + (2y + 1 - n)^2 <= n^2.
static func _disk(n: int) -> Array[Vector2i]:
    var disk: Array[Vector2i] = []
    for y in n:
        for x in n:
            var dx := 2 * x + 1 - n
            var dy := 2 * y + 1 - n
            if dx * dx + dy * dy <= n * n:
                disk.append(Vector2i(x, y))
    return disk

static func _from_mask(mask: Array[String]) -> Array[Vector2i]:
    var found: Array[Vector2i] = []
    for y in mask.size():
        for x in mask[y].length():
            if mask[y][x] == "#":
                found.append(Vector2i(x, y))
    return found

# Quarter turns clockwise. A turn maps (x, y) to (max_y - y, x), which keeps the
# box in the positive quarter, so (0, 0) stays the top-left corner of the box.
static func _rotated(footprint: Array[Vector2i], quarter_turns: int) -> Array[Vector2i]:
    var current := footprint
    for _turn in posmod(quarter_turns, 4):
        var max_y := 0
        for cell in current:
            max_y = maxi(max_y, cell.y)
        var turned: Array[Vector2i] = []
        for cell in current:
            turned.append(Vector2i(max_y - cell.y, cell.x))
        current = turned
    return current

static func _sorted(footprint: Array[Vector2i]) -> Array[Vector2i]:
    var result := footprint.duplicate()
    result.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
        return a.y < b.y or (a.y == b.y and a.x < b.x))
    return result
