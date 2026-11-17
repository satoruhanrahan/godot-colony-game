class_name Bloomery
extends FireWorks

# THE BLOOMERY (tier 2 of the iron chain, hidden until the Mining star is returned home: see unlocks.gd). A clay furnace built from 6 clay and 6 flat stones, outdoors, with a standing spot in
# front. LOAD it with iron ore (ore_per_batch = 4) and charcoal (charcoal_per_batch = 2), ONE item per E press, LIGHT it with the fire starter (E held), and it SMELTS UNATTENDED for
# smelt_time (default 90 s of game time, through sleep and the sleep skip) into blooms_per_batch (3) IRON BLOOMS to collect (E with empty hands, one at a time). A bloom is forged into an
# ingot at the Forge (forge.gd press_bloom).
# THE CLAY LINING lasts bloomery_lining_smelts (5) batches. At 0 it says "The lining is spent. Relining needs clay." and takes no ore or charcoal until 3 clay (reline_clay) have been carried
# in (one per E press) and reline_time (5 s) has passed. Set bloomery_lining_smelts to 0 to turn the upkeep off. Hover: "Bloomery: smelting, 70 s left. Lining 3/5".
# The picture: sprites/bloomery.png (unlit, one 32x32 picture) and sprites/bloomery_in_use.png (lit, a strip of four 32x32 frames); a missing unlit one is the lit frame darkened.

const ART_UNLIT: String = "res://sprites/bloomery.png"
const ART_LIT: String = "res://sprites/bloomery_in_use.png"
const SPENT_TEXT: String = "The lining is spent. Relining needs clay."

# What the bloomeries have taken in and given (the bug-bash balances the iron of the world against these).
static var ore_used_total: int = 0
static var charcoal_used_total: int = 0
static var blooms_made_total: int = 0
static var clay_used_total: int = 0

@export var ore_per_batch: int = 4
@export var charcoal_per_batch: int = 2
@export var blooms_per_batch: int = 3
@export var smelt_time: float = 90.0
@export var bloomery_lining_smelts: int = 5
@export var reline_clay: int = 3
@export var reline_time: float = 5.0

var ore_in: int = 0
var charcoal_in: int = 0
var lining_left: int = -1
var clay_in: int = 0
var relining: bool = false

func _ready() -> void:
	if lining_left < 0:
		lining_left = bloomery_lining_smelts
	super._ready()

func works_kind() -> String:
	return "bloomery"

func display_title() -> String:
	return "Bloomery"

func upkeep_on() -> bool:
	return bloomery_lining_smelts > 0

func lining_spent() -> bool:
	return upkeep_on() and lining_left <= 0

func reload_verb(kind: StringName) -> String:
	return "fw_reline" if kind == &"clay" else "fw_load"

func load_block(kind: StringName) -> String:
	if output > 0 and kind != &"clay":
		return "Collect the blooms first."
	if relining:
		return "It is being relined."
	if run_left > 0.0 or lit:
		return "It is burning."
	if kind == &"clay":
		if not lining_spent():
			return "The lining is fine."
		if clay_in >= reline_clay:
			return "It is being relined."
		return ""
	if lining_spent():
		return SPENT_TEXT
	if kind == &"iron_ore":
		return "It has enough ore." if ore_in >= ore_per_batch else ""
	if kind == &"charcoal":
		return "It has enough charcoal." if charcoal_in >= charcoal_per_batch else ""
	return "That does not go in there."

func load_one(kind: StringName) -> String:
	match kind:
		&"iron_ore":
			ore_in += 1
		&"charcoal":
			charcoal_in += 1
		&"clay":
			clay_in += 1
			clay_used_total += 1
			ItemLedger.note_used(&"clay", 1)
			if clay_in >= reline_clay:
				relining = true
				run_total = reline_time
				run_left = reline_time
	return ""

func ready_block() -> String:
	if relining:
		return "It is being relined."
	if output > 0:
		return "Collect the blooms first."
	if lining_spent():
		return SPENT_TEXT
	if ore_in < ore_per_batch or charcoal_in < charcoal_per_batch:
		return "Needs %d iron ore and %d charcoal: %d/%d ore, %d/%d charcoal" % [ore_per_batch, charcoal_per_batch, ore_in, ore_per_batch, charcoal_in, charcoal_per_batch]
	return ""

func begin_run() -> void:
	run_total = smelt_time
	run_left = smelt_time

func finish_run() -> void:
	if relining:
		relining = false
		clay_in = 0
		lining_left = bloomery_lining_smelts
		return
	ore_used_total += ore_in
	charcoal_used_total += charcoal_in
	ItemLedger.note_used(&"iron_ore", ore_in)
	ItemLedger.note_used(&"charcoal", charcoal_in)
	ore_in = 0
	charcoal_in = 0
	if upkeep_on():
		lining_left = maxi(0, lining_left - 1)
	output = blooms_per_batch
	output_kind = &"bloom"
	blooms_made_total += blooms_per_batch
	ItemLedger.note_made(&"bloom", blooms_per_batch)

func holds_of(kind: StringName) -> int:
	match kind:
		&"iron_ore":
			return ore_in
		&"charcoal":
			return charcoal_in
		&"bloom":
			return output if output_kind == &"bloom" else 0
		&"clay":
			return clay_in
	return 0

func lining_text() -> String:
	return "Lining %d/%d" % [lining_left, bloomery_lining_smelts] if upkeep_on() else ""

func state_text() -> String:
	var what: String
	if relining:
		what = "relining, %s" % _time_left_text()
	elif output > 0:
		what = "%d bloom%s ready" % [output, "" if output == 1 else "s"]
	elif lit or run_left > 0.0:
		what = "smelting, %s" % _time_left_text()
	elif lining_spent():
		what = SPENT_TEXT
		if clay_in > 0:
			what += " Clay %d/%d." % [clay_in, reline_clay]
	elif ore_in >= ore_per_batch and charcoal_in >= charcoal_per_batch:
		what = "loaded, ready to light"
	elif ore_in > 0 or charcoal_in > 0:
		what = "loading: ore %d/%d, charcoal %d/%d" % [ore_in, ore_per_batch, charcoal_in, charcoal_per_batch]
	else:
		what = "empty"
	var lining: String = lining_text()
	if lining != "" and not lining_spent():
		what += ". " + lining
	return what

func take_output(player) -> String:
	var msg: String = super.take_output(player)
	if output <= 0:
		output_kind = &""
	return msg

func save_extra() -> Dictionary:
	return {"ore_in": ore_in, "charcoal_in": charcoal_in, "lining_left": lining_left, "clay_in": clay_in, "relining": relining}

func load_extra(d: Dictionary) -> void:
	ore_in = int(d.get("ore_in", 0))
	charcoal_in = int(d.get("charcoal_in", 0))
	lining_left = int(d.get("lining_left", bloomery_lining_smelts))
	clay_in = int(d.get("clay_in", 0))
	relining = bool(d.get("relining", false))

func art_frames(is_lit: bool) -> Dictionary:
	var lit_frames: Array[Texture2D] = []
	if ResourceLoader.exists(ART_LIT):
		lit_frames = FireWorks.strip_frames(ART_LIT, 32, 32)
	if is_lit and not lit_frames.is_empty():
		return {"frames": lit_frames, "durations": FireWorks.json_durations(ART_LIT, lit_frames.size(), 0.1), "placeholder": false}
	if ResourceLoader.exists(ART_UNLIT):
		var plain: Array[Texture2D] = FireWorks.strip_frames(ART_UNLIT, 32, 32)
		if not plain.is_empty():
			return {"frames": [plain[0]], "durations": [0.15], "placeholder": false}
	# (the unlit picture is missing: the lit one darkened)
	var one: Array[Texture2D] = [lit_frames[0]] if not lit_frames.is_empty() else []
	return {"frames": one, "durations": [0.15], "placeholder": true, "modulate": Color(0.6, 0.6, 0.6)}
