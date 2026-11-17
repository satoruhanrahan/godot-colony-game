class_name HeavyItem
extends RefCounted

# THE HEAVY ITEMS: the things that are too big to hold, so a person drags them on a rope (LogDragger) one at a time and never takes them through a door: the LOG and the LARGE STONE.
# They share the drag (the dragger, the "heavy" weight class, the one-thing-at-a-time rule) but they are DIFFERENT ITEMS, each with its own id, name, picture and rules; nothing
# that names or matches a dragged thing may say "log" for a stone. Everything that asks "what is he dragging?" asks kind_of(node) (the id) and reads the name, the picture
# and the rules from this table:
#
#   name / icon     what the slot, the hover line and the messages call it
#   hauling         the Orders panel's text ("Hauling a log", "Hauling a large stone")
#   fuel / sawable / store   what it may be burnt as, loaded into a pit saw or sawmill as, or put into the Storage's stock as. A stone is none of these: it is stood in the
#                   Storage's YARD (one stone each, in a row, never mixed with the logs' stock) or used up by a blueprint that lists it.
#   stack           how it is stored: "stock" = a count in the Storage (logs_stored), "yard" = lying in a row beside the Storage's door (large_stone.in_yard)
#
# A node says what it is with the meta "heavy_kind" (the Trunk of a tree: set in tree.gd; a LargeStone: heavy_kind()); a dragged thing that says nothing is a log.

const KINDS: Dictionary = {
	&"log": {
		"name": "Log", "icon": "res://sprites/tree_trunk.png", "hauling": "Hauling a log", "drop": "Drop log",
		"fuel": true, "sawable": true, "store": true, "stack": "stock",
	},
	&"large_stone": {
		"name": "Large stone", "icon": "res://sprites/large_stone.png", "hauling": "Hauling a large stone", "drop": "Drop large stone",
		"fuel": false, "sawable": false, "store": false, "stack": "yard",
	},
}

static func is_heavy(kind: StringName) -> bool:
	return KINDS.has(kind)

# The id of a dragged node: &"large_stone", else &"log" (&"" for nothing).
static func kind_of(node) -> StringName:
	if node == null or not is_instance_valid(node):
		return &""
	if node.has_meta(&"heavy_kind"):
		return node.get_meta(&"heavy_kind")
	if node.has_method("heavy_kind"):
		return node.heavy_kind()
	return &"log"

static func name_of(kind: StringName) -> String:
	return String(KINDS.get(kind, {}).get("name", String(kind)))

static func hauling_text(kind: StringName) -> String:
	return String(KINDS.get(kind, {}).get("hauling", "Hauling"))

static func drop_text(kind: StringName) -> String:
	return String(KINDS.get(kind, {}).get("drop", "Drop"))

static func can(kind: StringName, rule: String) -> bool:
	return bool(KINDS.get(kind, {}).get(rule, false))

# The picture for the slot: the same one the item has everywhere else (a stone: Items / StoneArt, a log: the trunk).
static func texture(kind: StringName) -> Texture2D:
	if kind == &"large_stone":
		return load("res://scripts/items.gd").texture(&"large_stone")
	var path: String = String(KINDS.get(kind, {}).get("icon", ""))
	return load(path) if path != "" and ResourceLoader.exists(path) else null
