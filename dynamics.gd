extends RefCounted

# Dynamic obstacles: WHEN does something change? Logic only, no state, no randomness.
#
# A dynamic obstacle (see scenarios.gd) has named poses and events. An event says
# "when this TRIGGER happens, go to this pose". This file answers one question:
# is a trigger met right now? World keeps which events already fired and applies the
# pose changes, the Swarm supplies the situation (the context).
#
# The context is a dictionary:
#   "mission_active"  true while a mission is running (planning, moving, replanning)
#   "time"            seconds since the mission started (the mission clock)
#   "anchor"          the swarm's center cell
#   "key"             true on the frame the test key (T) goes down
#
# Triggers:
#   {"type": "time", "seconds": s}     fires once the mission clock reaches s
#   {"type": "waypoint", "cell": c}    fires when the swarm center stands on c
#   {"type": "region", "rect": r}      fires when the swarm center is inside the Rect2i r
#   {"type": "key"}                    fires when the test key is pressed
# Time, waypoint and region triggers only count during a mission, so driving around
# by hand never changes the world. The key works at any time.

static func trigger_met(trigger: Dictionary, context: Dictionary) -> bool:
    var kind: String = trigger.get("type", "")
    if kind == "key":
        return bool(context.get("key", false))
    if not bool(context.get("mission_active", false)):
        return false
    match kind:
        "time":
            return float(context.get("time", 0.0)) >= float(trigger.get("seconds", 0.0))
        "waypoint":
            return context.get("anchor", Vector2i(-1, -1)) == trigger.get("cell", Vector2i(-2, -2))
        "region":
            var rect: Rect2i = trigger.get("rect", Rect2i())
            var anchor: Vector2i = context.get("anchor", Vector2i(-1, -1))
            return rect.has_point(anchor)
    return false

# The pose an event moves to: the named pose, or for "cycle" the next pose of the
# obstacle's cycle list after `current`.
static func target_pose(definition: Dictionary, event: Dictionary, current: String) -> String:
    var wanted: String = event.get("to", "")
    if wanted != "cycle":
        return wanted
    var order: Array = definition.get("cycle", [])
    if order.is_empty():
        return current
    var at := order.find(current)
    return order[(at + 1) % order.size()]

# Events that never run out: a key event can fire again and again, any other event
# fires once.
static func repeats(event: Dictionary) -> bool:
    return event.get("trigger", {}).get("type", "") == "key"
