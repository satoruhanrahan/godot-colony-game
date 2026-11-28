class_name ColonistHit
extends RefCounted

# THE ONE HIT BOX OF A COLONIST, for clicking him and for the cursor hover freeze (colonist_picker.gd): at least MIN_SIZE (24 x 32 px) round his body whatever the sprite is, the colonist
# NEAREST to the point wins when several overlap, and the point is where the mouse button was PRESSED (a walking colonist is selected where he was when I clicked, not where he has got to).
# `margin` grows the box (the hover freeze uses HOVER_MARGIN: the cursor within 16 px of his body stops him).

const MIN_SIZE: Vector2 = Vector2(24.0, 32.0)
const HOVER_MARGIN: float = 16.0

# His box in the world: 24 x 32, feet (his origin) near the bottom, the head at the top.
static func rect_of(c: Node2D) -> Rect2:
	return Rect2(c.global_position + Vector2(-MIN_SIZE.x * 0.5, -MIN_SIZE.y + 5.0), MIN_SIZE)

# The colonist whose (grown) box holds the world point, the nearest to it when several do; null when none. People who are indoors, dead or hidden cannot be hit.
static func at_world(tree: SceneTree, world_pos: Vector2, margin: float = 0.0) -> Node:
	var best: Node = null
	var best_d: float = INF
	# (a colonist's box reaches less than 64 px from his feet)
	for c in SpatialIndex.near(tree, "colonists", [world_pos], 64.0 + margin):
		if not is_instance_valid(c) or c.dead or not c.visible or hidden_in_room(c):
			continue
		var r: Rect2 = rect_of(c).grow(margin)
		if not r.has_point(world_pos):
			continue
		var d: float = world_pos.distance_to(rect_of(c).get_center())
		if d < best_d:
			best_d = d
			best = c
	return best

# Out of the player's sight in a room (the house he is not in). A colonist at work in the mine is seen while the player is down there, in the cells he can see (lit or remembered): in the dark
# he is hidden, and cannot be hit.
static func hidden_in_room(c: Node2D) -> bool:
	if not c.in_room:
		return false
	var mine: MineInterior = MineInterior.at_point(c.global_position)
	if mine == null:
		return true
	return not (mine.player_inside and mine.is_seen(mine.cell_of(c.global_position)))

# An item lying under the point that is nearer the point than the colonist's body is: a click there is for the item (the colonist's box is generous, the item is not to be lost under it).
static func pickup_nearer(tree: SceneTree, world_pos: Vector2, c: Node2D) -> bool:
	# (the upper part of his box - the head and the shoulders - is always for him: an item lies at his feet)
	if world_pos.y < rect_of(c).get_center().y - 4.0:
		return false
	var body_d: float = world_pos.distance_to(rect_of(c).get_center())
	for it in SpatialIndex.around(tree, "ground_items", Rect2(world_pos, Vector2.ZERO), 32.0):
		if not is_instance_valid(it) or it.is_queued_for_deletion() or not it.visible:
			continue
		var r: Rect2 = it.hover_rect()
		if r.has_point(world_pos) and world_pos.distance_to(r.get_center()) < body_d:
			return true
	return false
