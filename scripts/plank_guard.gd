class_name PlankGuard
extends RefCounted

# KEEP THE PLANKS FOR THE PIT SAW (a general rule). The pit saw is how planks are made, so until one has been BUILT nothing else may use up the planks it still needs: no blueprint that costs
# planks can be placed and no recipe that uses planks can be made if that would leave fewer planks in the world (storages, stacks lying about, and what people carry) than the pit saw
# still needs. The amount comes from the pit saw's own definition (its PLANKS_REQUIRED, or what a marked / half-dug one still lacks), never a number written here. Once a pit saw is built
# the rule is off. (Planks already delivered to some blueprint are spent: they are not in the count.)

const TEXT: String = "Keep the planks for the pit saw"

static var _definition: int = -1
# The rule can be switched off (the older self-check worlds place buildings with no pit saw built and are not about planks; world 28 switches it on).
static var enabled: bool = true

# The planks a pit saw needs, from its definition (pit_saw.gd's PLANKS_REQUIRED export).
static func definition_planks() -> int:
	if _definition < 0:
		var probe: Node = (load("res://scripts/pit_saw.gd") as GDScript).new()
		_definition = int(probe.PLANKS_REQUIRED)
		probe.free()
	return _definition

# The planks that must stay: 0 once a pit saw is built; else what the pit saw still lacks (the least of the unbuilt ones', or the definition when none is placed yet).
static func needed(tree: SceneTree) -> int:
	var lacking: int = -1
	for pit in tree.get_nodes_in_group("pit_saws"):
		if pit.is_queued_for_deletion():
			continue
		if pit.is_built():
			return 0
		var missing: int = int(pit.planks_missing())
		lacking = missing if lacking < 0 else mini(lacking, missing)
	return definition_planks() if lacking < 0 else lacking

# Every plank that is free to be used: in the storages, in the stacks lying about, in the hands of the player and the colonists.
static func free_planks(tree: SceneTree) -> int:
	var n: int = 0
	for s in tree.get_nodes_in_group("storages"):
		n += int(s.planks_stored)
	for p in tree.get_nodes_in_group("plank_piles"):
		if not p.is_queued_for_deletion():
			n += int(p.count)
	var player: Node = tree.get_first_node_in_group("player")
	if player != null:
		n += int(player.carrying_planks)
	for c in tree.get_nodes_in_group("colonists"):
		var ai = c.get("order_ai")
		if ai != null and ai.hands != null and ai.hands.kind == &"plank":
			n += int(ai.hands.amount)
	return n

# Would using `cost` planks leave too few for the pit saw?
static func blocks(tree: SceneTree, cost: int) -> bool:
	if cost <= 0 or not enabled:
		return false
	var need: int = needed(tree)
	return need > 0 and free_planks(tree) - cost < need

# The planks a building type takes from the world (the pit saw's own planks are its business, not another use).
static func type_cost(type: BuildingType) -> int:
	if type == null or type.cost_type != "planks":
		return 0
	return type.plank_cost
