class_name DrawLayers
extends RefCounted

# THE DRAW LAYERS, in ONE place. Everything that is drawn in the world gets its z_index from here (the .tscn files that cannot read a constant carry the same numbers and say so).
# Within one layer the order is the engine's: the world root is y-sorted, so nodes of the same z are drawn by their global y (their FOOT / base point), lower y first (behind);
# nodes at the same y by tree order.
#
#   GROUND        -10  terrain, ocean, the stream and its pond, the shore pieces and sand: the flat world itself. Never y-sorted by anything standing on it, always below everything.
#   GROUND_DECOR   -5  flat things lying ON the ground: the boardwalk planks, field plots, bed decals, floor blueprints, the pit-saw pit, doorsteps, paths, shadows. Above the
#                      terrain, below EVERY character, item and building.
#   OBJECTS         0  everything that stands up and is y-sorted by its base point: characters, trees, bushes, buildings, items, posts and bollards, the ship, the gangway steps.
#                      (Parts of one object may sit a point or two above or below, e.g. a carried item over its carrier: up to +-3.)
#   OVERHEAD       10  effects drawn over the objects: fire glow, work particles, the build ghost, the carried-box ghost.
#   LABELS         20  floating information: bars, hover names, prompts, counters, work overlays.
#   DEBUG         100  debug overlays only.
#
# A flat thing must never be at OBJECTS (it would be y-sorted against characters and could hide one); a standing thing must never be at GROUND or GROUND_DECOR (it would be under
# a character standing in front of it). The self-check (game_clock world 26) prints every node whose z breaks this.

const GROUND: int = -10
const GROUND_DECOR: int = -5
const OBJECTS: int = 0
const OVERHEAD: int = 10
const LABELS: int = 20
const DEBUG: int = 100

const ALL: Array[int] = [GROUND, GROUND_DECOR, OBJECTS, OVERHEAD, LABELS, DEBUG]
# How far from a layer the parts of one object may sit.
const SUB_LAYER_TOLERANCE: int = 3

static func name_of(z: int) -> String:
	if absi(z - GROUND) <= SUB_LAYER_TOLERANCE:
		return "GROUND"
	if absi(z - GROUND_DECOR) <= SUB_LAYER_TOLERANCE:
		return "GROUND_DECOR"
	if absi(z - OBJECTS) <= SUB_LAYER_TOLERANCE:
		return "OBJECTS (y-sorted)"
	if absi(z - OVERHEAD) <= SUB_LAYER_TOLERANCE:
		return "OVERHEAD"
	if absi(z - LABELS) <= SUB_LAYER_TOLERANCE:
		return "LABELS"
	if absi(z - DEBUG) <= SUB_LAYER_TOLERANCE:
		return "DEBUG"
	return "?? %d (breaks the layers)" % z

# Is this z one of the layers (or a sub-layer of one)?
static func is_valid(z: int) -> bool:
	for layer in ALL:
		if absi(z - layer) <= SUB_LAYER_TOLERANCE:
			return true
	return false

# The z a node is actually drawn at: its own, plus every ancestor's while z_as_relative.
static func effective_z(node: CanvasItem) -> int:
	var z: int = 0
	var cur: Node = node
	while cur != null:
		if cur is CanvasItem:
			z += (cur as CanvasItem).z_index
			if not (cur as CanvasItem).z_as_relative:
				break
		cur = cur.get_parent()
	return z

# Is `a` drawn OVER `b` (the engine's rule for two nodes of a y-sorted world root: z first, then the global y of the sort point, then tree order)?
static func drawn_over(a: Node2D, b: Node2D) -> bool:
	var za: int = effective_z(a)
	var zb: int = effective_z(b)
	if za != zb:
		return za > zb
	# (below the objects layer nothing y-sorts: flat layers are ordered by tree order only; at OBJECTS and above the world's y-sort applies)
	if za >= OBJECTS - SUB_LAYER_TOLERANCE and za <= OBJECTS + SUB_LAYER_TOLERANCE:
		if not is_equal_approx(a.global_position.y, b.global_position.y):
			return a.global_position.y > b.global_position.y
	return _later_in_tree(a, b)

static func _later_in_tree(a: Node, b: Node) -> bool:
	# the one lower in the tree order (later in a pre-order walk) is drawn later, i.e. over
	var pa: Array = _path_indices(a)
	var pb: Array = _path_indices(b)
	for i in mini(pa.size(), pb.size()):
		if pa[i] != pb[i]:
			return pa[i] > pb[i]
	return pa.size() > pb.size()

static func _path_indices(n: Node) -> Array:
	var out: Array = []
	var cur: Node = n
	while cur != null and cur.get_parent() != null:
		out.append(cur.get_index())
		cur = cur.get_parent()
	out.reverse()
	return out
