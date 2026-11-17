class_name CharcoalBurn
extends FireWorks

# THE CHARCOAL BURN (tier 2 of the iron chain, hidden until the Mining star is returned home: see unlocks.gd). A low mound built from 4 flat stones, outdoors, 2 cells wide. LOAD it with
# 3 logs (dragged in with the rope, E at it) or 9 branches (one per press; a log counts as branches_per_log = 3 of them, so any mix of 9 branches' worth), LIGHT it with the fire starter
# (E held), and it BURNS UNATTENDED for charcoal_burn_time (default 90 s of game time: it goes on while he sleeps and through the sleep skip) and gives charcoal_per_burn (6) CHARCOAL
# to collect (E with empty hands, one at a time). Hover: its state and the time left. The picture is sprites/charcoal_burn.png (unlit) and charcoal_burn_lit.png (a strip of 64x32 frames)
# when they exist; until then a drawn placeholder (sprites/charcoal_burn_placeholder.png, tinted and glowing while it burns).

const PLACEHOLDER: String = "res://sprites/charcoal_burn_placeholder.png"
const ART_UNLIT: String = "res://sprites/charcoal_burn.png"
const ART_LIT: String = "res://sprites/charcoal_burn_lit.png"

# Every charcoal all the burns have ever made, and every log and branch they have taken (the bug-bash balances against these).
static var charcoal_made_total: int = 0
static var wood_used_total: int = 0

@export var charcoal_burn_time: float = 90.0
@export var charcoal_per_burn: int = 6
@export var logs_needed: int = 3
@export var branches_per_log: int = 3

# What is loaded, in branches' worth (a log is branches_per_log of them).
var wood: int = 0

func _init() -> void:
	cells = Vector2i(2, 1)

func works_kind() -> String:
	return "charcoal_burn"

func display_title() -> String:
	return "Charcoal burn"

func capacity() -> int:
	return logs_needed * branches_per_log

func load_block(kind: StringName) -> String:
	if output > 0:
		return "Collect the charcoal first."
	if run_left > 0.0 or lit:
		return "It is burning."
	if kind != &"log" and kind != &"branch":
		return "Only wood goes in there."
	var value: int = branches_per_log if kind == &"log" else 1
	if wood + value > capacity():
		return "It is full."
	return ""

func load_one(kind: StringName) -> String:
	var value: int = branches_per_log if kind == &"log" else 1
	wood += value
	return ""

func ready_block() -> String:
	if output > 0:
		return "Collect the charcoal first."
	if wood < capacity():
		return "Needs %d logs (or %d branches): %d/%d loaded" % [logs_needed, capacity(), wood, capacity()]
	return ""

func begin_run() -> void:
	run_total = charcoal_burn_time
	run_left = charcoal_burn_time

func finish_run() -> void:
	wood_used_total += wood
	wood = 0
	output = charcoal_per_burn
	output_kind = &"charcoal"
	charcoal_made_total += charcoal_per_burn
	ItemLedger.note_made(&"charcoal", charcoal_per_burn)

func holds_of(kind: StringName) -> int:
	return output if kind == output_kind and output_kind == &"charcoal" else 0

func state_text() -> String:
	if output > 0:
		return "%d charcoal ready" % output
	if lit or run_left > 0.0:
		return "burning, %s" % _time_left_text()
	if wood <= 0:
		return "empty"
	if wood >= capacity():
		return "loaded, ready to light"
	return "%d/%d wood loaded (a log counts %d)" % [wood, capacity(), branches_per_log]

func take_output(player) -> String:
	var msg: String = super.take_output(player)
	if output <= 0:
		output_kind = &""
	return msg

func save_extra() -> Dictionary:
	return {"wood": wood}

func load_extra(d: Dictionary) -> void:
	wood = int(d.get("wood", 0))

func art_frames(is_lit: bool) -> Dictionary:
	var path: String = ART_LIT if is_lit and ResourceLoader.exists(ART_LIT) else ART_UNLIT
	if ResourceLoader.exists(path):
		var frames: Array[Texture2D] = FireWorks.strip_frames(path, 64, 32)
		if not frames.is_empty():
			return {"frames": frames if is_lit else [frames[0]], "durations": FireWorks.json_durations(path, frames.size()), "placeholder": false}
	var tex: Texture2D = load(PLACEHOLDER) if ResourceLoader.exists(PLACEHOLDER) else null
	var arr: Array[Texture2D] = []
	if tex != null:
		arr.append(tex)
	return {"frames": arr, "durations": [0.15], "placeholder": true, "modulate": Color(1.1, 0.82, 0.68) if is_lit else Color(1, 1, 1)}
