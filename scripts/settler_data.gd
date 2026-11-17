class_name SettlerData
extends RefCounted

# THE SETTLERS' DATA (res://data/settlers.json): the pool of names, the backgrounds and the work multiplier. A settler has a name nobody alive uses, a palette from the
# curated list (PaletteList.unused_palette: never one in use) and a background; the background gives `work_multiplier` (1.15) in the matching role and 1.0 otherwise.

const PATH: String = "res://data/settlers.json"
const NONE: StringName = &"none"

static var _data: Dictionary = {}

static func data() -> Dictionary:
	if _data.is_empty():
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		_data = parsed if parsed is Dictionary else {}
	return _data

static func work_multiplier() -> float:
	return float(data().get("work_multiplier", 1.15))

static func names() -> Array:
	return data().get("names", [])

static func backgrounds() -> Array:
	return data().get("backgrounds", [])

static func background(id: StringName) -> Dictionary:
	for b in backgrounds():
		if StringName(b["id"]) == id:
			return b
	return {"id": "none", "role": "", "label": "a labourer", "plural": "labourers"}

# The role (&"farmer" ...) a background works best at, &"" for none.
static func role_of(id: StringName) -> StringName:
	return StringName(background(id).get("role", ""))

# A random background id (any of them, "none" included).
static func random_background(rng: RandomNumberGenerator) -> StringName:
	var all: Array = backgrounds()
	return StringName(all[rng.randi_range(0, all.size() - 1)]["id"])

# A name nobody alive has (the living ones are in `used`): the first free one from a random start; with every name taken, one with a number.
static func pick_name(used: Array, rng: RandomNumberGenerator) -> String:
	var pool: Array = names()
	if pool.is_empty():
		return "Settler"
	var start: int = rng.randi_range(0, pool.size() - 1)
	for i in pool.size():
		var candidate: String = String(pool[(start + i) % pool.size()])
		if not used.has(candidate):
			return candidate
	var n: int = 2
	while used.has("%s %d" % [pool[start], n]):
		n += 1
	return "%s %d" % [pool[start], n]

# "two farmers and a carpenter" for a list of background ids.
static func people_text(ids: Array) -> String:
	if ids.is_empty():
		return "nobody"
	var counts: Dictionary = {}
	var order: Array = []
	for id in ids:
		if not counts.has(id):
			order.append(id)
		counts[id] = int(counts.get(id, 0)) + 1
	var parts: Array = []
	for id in order:
		var b: Dictionary = background(StringName(id))
		var n: int = int(counts[id])
		parts.append(String(b["label"]) if n == 1 else "%s %s" % [_number_word(n), b["plural"]])
	if parts.size() == 1:
		return String(parts[0])
	return "%s and %s" % [", ".join(parts.slice(0, parts.size() - 1)), parts[parts.size() - 1]]

static func _number_word(n: int) -> String:
	return ["none", "one", "two", "three", "four", "five", "six"][clampi(n, 0, 6)]
