class_name ItemLedger
extends RefCounted

# THE LEDGER of the iron chain's items: every clay, iron ore, charcoal, iron bloom and iron ingot that is made or used up is noted here by the code that does it (a clay deposit, the mine,
# a charcoal burn, a bloomery, the Forge, a blueprint, a ship), so the bug-bash can say whether the count of an item in the world changed without something explaining it:
#   what is in the world now = what was there at the start + made - used.
# (Nothing in the game reads this: it only counts.)

static var made: Dictionary = {}
static var used: Dictionary = {}

static func note_made(kind: StringName, n: int = 1) -> void:
	made[kind] = int(made.get(kind, 0)) + n

static func note_used(kind: StringName, n: int = 1) -> void:
	used[kind] = int(used.get(kind, 0)) + n

static func made_of(kind: StringName) -> int:
	return int(made.get(kind, 0))

static func used_of(kind: StringName) -> int:
	return int(used.get(kind, 0))

static func reset() -> void:
	made.clear()
	used.clear()

# How many of an item the world holds right now: lying on the ground (not carried), in crates, in hands (the player's and the colonists'), inside the charcoal burns and the bloomeries
# (what is loaded and what waits to be collected), and (iron ingots / ore) nothing else. `tree` is the scene tree.
static func in_world(tree: SceneTree, kind: StringName) -> int:
	var n: int = 0
	for it in tree.get_nodes_in_group("ground_items"):
		if is_instance_valid(it) and not it.is_queued_for_deletion() and it.kind == kind:
			n += 1
	for crate in tree.get_nodes_in_group("crates"):
		if is_instance_valid(crate) and not crate.is_queued_for_deletion():
			n += crate.count_of(kind)
	var player: Node = tree.get_first_node_in_group("player")
	if player != null and player.hands.kind == kind:
		n += maxi(1, int(player.hands.amount))
	for c in tree.get_nodes_in_group("colonists"):
		if is_instance_valid(c) and "order_ai" in c:
			if c.order_ai.hands.kind == kind:
				n += maxi(1, int(c.order_ai.hands.amount))
			elif c.order_ai.carrying.get("kind", &"") == kind:
				n += 1
	for fw in tree.get_nodes_in_group("fire_works"):
		if is_instance_valid(fw) and not fw.is_queued_for_deletion():
			n += fw.holds_of(kind)
	for b in tree.get_nodes_in_group("buildings"):
		if is_instance_valid(b) and not b.is_queued_for_deletion() and "materials_ready" in b:
			n += int(b.materials_ready.get(String(kind), 0))
	return n
