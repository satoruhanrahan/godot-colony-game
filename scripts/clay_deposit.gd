class_name ClayDeposit
extends Node2D

# A CLAY DEPOSIT on a bank of the stream (placed from the island seed by IslandGen._place_clay: 8 to 12 of them; GameStart._place_clay_deposits makes them), 15 clay each. Clay is a normal
# resource from the start (nothing but the tier-2 iron chain uses it yet; bricks and pots will).
# DIGGING: with the SHOVEL (the same tool that digs the pit saw's hole; its id is the ONE config value ToolConfig.clay_tool) in his hands the player holds E at it (the hold repeats the
# press; letting go keeps what was done: kept_left); without it "Needs a shovel". One dig takes clay_dig_time (5 s; a tired or hungry player takes longer), wears the shovel by
# clay_dig_wear (2) when it is done, plays the shovel's own `dig` animation (the shared work "dig": the one the pit saw's hole is dug with) and gives 1 CLAY lying beside the cell.
# After the last clay the deposit becomes a small CLAY PIT: walkable, no more clay (a darkened placeholder of the same tile until its own picture is drawn). One user at a time.
# Hover: "Clay deposit (12 left)" / "Clay pit". Saved: {cell, left, pit} (Colony.workshop_state, matched back by cell).

signal dug(deposit: Node2D, clay_left: int)

const WorkFx = preload("res://scripts/work_fx.gd")
const Items = preload("res://scripts/items.gd")
const ToolConfig = preload("res://scripts/tool_config.gd")
const WaterMap = preload("res://scripts/water_map.gd")
const ART: String = "res://sprites/clay_deposit.png"
# THE PICTURE (clay_deposit.png, 32 x 32, opaque): a creek-bank tile like the shore pieces - the CLAY is along its NORTH edge (the bank, the land side) and the water is below. It is turned in exact
# quarter turns (Image.rotate_90: no blur, Nearest) so the clay faces the land beside the cell and the water edge faces the water: `turn` is the side the clay faces (0 N, 1 E, 2 S, 3 W), the same
# convention as ShorePainter. The pictures are made once per turn.
const SIDES: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]
const SIDE_NAMES: Array[String] = ["N", "E", "S", "W"]
static var _turned: Dictionary = {}
const NEEDS_SHOVEL: String = "Needs a shovel"

# What the press says without the digging tool in the hands ("Needs a shovel": the tool is the one config value ToolConfig.clay_tool).
static func needs_text() -> String:
	return "Needs a %s" % ToolWear.plain_name(ToolConfig.cfg().clay_tool)

# Every clay the deposits have ever given (the bug-bash balances the clay of the world against it).
static var clay_dug_total: int = 0
static var _pit_texture_cache: Texture2D = null

@export var clay_left: int = 15
@export var press_grace_seconds: float = 0.8

var cell: Vector2i = Vector2i.ZERO
var is_pit: bool = false
var claimed_by = null
# {"who", "left", "speed", "grace"}; empty when nobody is digging.
# (it only needs a frame while somebody is at work on it)
var job: Dictionary = {}:
	set(value):
		job = value
		set_process(not job.is_empty())
# Seconds still to dig of a lump the player stopped half way (-1: none): never lost silently.
var kept_left: float = -1.0
var clay_total: int = 15
var sprite: Sprite2D
# The side the clay faces (the land side): 0 N, 1 E, 2 S, 3 W; and what the cell is: "bank" (land on exactly one side: the case the placement picks), "peninsula" (land on three sides: the clay faces
# the side opposite the one water side), "bend" (land on two adjacent sides: the clay faces north or south, the straighter bank), "none" (no land beside it: the picture as drawn).
var turn: int = 0
var orientation_kind: String = "none"
var land_side_names: String = ""
var _oriented: bool = false

# The sides of a cell that touch dry land, as indices (0 N, 1 E, 2 S, 3 W).
static func land_sides(cell: Vector2i) -> Array[int]:
	var out: Array[int] = []
	for i in 4:
		if WaterMap.kind_at_tile(cell + SIDES[i]) == WaterMap.LAND:
			out.append(i)
	return out

# The orientation rule, in ONE place: {"turn", "kind", "sides"}.
#   - land on exactly one side: the clay faces that side (the case the placement picks);
#   - land on three sides (a peninsula of water pushing into the land): the clay faces the side opposite the single water side, so the water edge of the picture faces the water;
#   - land on two adjacent sides (a bend: it would need a corner picture): the clay faces north or south, whichever of the two it is (the straighter bank);
#   - land on two opposite sides, on all four or on none: the picture as drawn.
static func orientation_for(cell: Vector2i) -> Dictionary:
	return orientation_from_sides(land_sides(cell))

# The same rule on a list of land sides (ascending indices), for the self-check.
static func orientation_from_sides(sides: Array[int]) -> Dictionary:
	if sides.size() == 1:
		return {"turn": sides[0], "kind": "bank", "sides": sides}
	if sides.size() == 3:
		var water_side: int = 0
		for i in 4:
			if not sides.has(i):
				water_side = i
		return {"turn": (water_side + 2) % 4, "kind": "peninsula", "sides": sides}
	if sides.size() == 2 and (sides[1] - sides[0]) % 2 == 1:
		return {"turn": 0 if sides.has(0) else 2, "kind": "bend", "sides": sides}
	return {"turn": 0, "kind": "none", "sides": sides}

# The picture turned `quarter_turns` times clockwise (exact: pixels are moved, never blended), made once.
static func turned(base: Texture2D, quarter_turns: int, key: String) -> Texture2D:
	var id: String = "%s:%d" % [key, quarter_turns % 4]
	if not _turned.has(id):
		var img: Image = base.get_image().duplicate()
		img.convert(Image.FORMAT_RGBA8)
		# (one exact move for each case: a quarter turn clockwise, a half turn, a quarter turn the other way)
		match quarter_turns % 4:
			1:
				img.rotate_90(CLOCKWISE)
			2:
				img.rotate_180()
			3:
				img.rotate_90(COUNTERCLOCKWISE)
		_turned[id] = ImageTexture.create_from_image(img)
	return _turned[id]

func orient() -> void:
	var o: Dictionary = orientation_for(cell)
	turn = int(o["turn"])
	orientation_kind = String(o["kind"])
	var names: PackedStringArray = []
	for i in (o["sides"] as Array):
		names.append(SIDE_NAMES[int(i)])
	land_side_names = "".join(names)
	_oriented = true

# One line for the debug overlay (F2) and the diagnostics: where the land is and how the picture is turned.
func describe() -> String:
	return "clay %s: land %s (%s), clay faces %s, turned %d deg" % [str(cell), land_side_names if land_side_names != "" else "-", orientation_kind, SIDE_NAMES[turn], turn * 90]
func _ready() -> void:
	clay_total = clay_left
	sprite = Sprite2D.new()
	sprite.name = "Sprite"
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.z_as_relative = false
	sprite.z_index = DrawLayers.GROUND_DECOR
	sprite.centered = true
	add_child(sprite)
	if not _oriented:
		orient()
	_refresh()
	SpatialIndex.track(self)
	set_process(not job.is_empty())

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

func _refresh() -> void:
	if is_pit:
		sprite.texture = turned(pit_texture(), turn, "pit")
		remove_from_group("clay_deposits")
		add_to_group("clay_pits")
	else:
		sprite.texture = turned(load(ART) if ResourceLoader.exists(ART) else pit_texture(), turn, "deposit")
		add_to_group("clay_deposits")
		remove_from_group("clay_pits")
	SpatialIndex.refresh(self)

# The pit's picture until its own art exists: the deposit's tile with the clay band darkened and a hollow dug in it (made in memory; nothing is written to the art folder).
static func pit_texture() -> Texture2D:
	if _pit_texture_cache != null:
		return _pit_texture_cache
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color("8fd3ff"))
	if ResourceLoader.exists(ART):
		img = (load(ART) as Texture2D).get_image().duplicate()
		img.convert(Image.FORMAT_RGBA8)
	for y in 12:
		for x in 32:
			var c: Color = img.get_pixel(x, y)
			img.set_pixel(x, y, Color(c.r * 0.6, c.g * 0.55, c.b * 0.5, c.a))
	for y in range(3, 9):
		for x in range(8, 25):
			var dx: float = (float(x) - 16.0) / 9.0
			var dy: float = (float(y) - 6.0) / 3.2
			if dx * dx + dy * dy <= 1.0:
				img.set_pixel(x, y, Color("4a2e24") if dx * dx + dy * dy > 0.45 else Color("33201a"))
	_pit_texture_cache = ImageTexture.create_from_image(img)
	return _pit_texture_cache

# --- What it says ---------------------------------------------------------------------------------------------------------------------------------

func readout() -> String:
	if is_pit:
		return "Clay pit"
	return "Clay deposit (%d left)" % clay_left

# (the interaction measures an unknown thing by this when it asks for its area)
func footprint_rect() -> Rect2:
	return hover_rect()

func hover_rect() -> Rect2:
	return Rect2(global_position + Vector2(-16, -16), Vector2(32, 32))

# Where he stands to dig: on the bank side of the cell (the stream is shallow and walkable), reached from the land the clay faces.
func interact_point() -> Vector2:
	return global_position + Vector2(SIDES[turn]) * 6.0

func is_busy() -> bool:
	return not job.is_empty()

func progress() -> float:
	if job.is_empty():
		return 0.0
	return clampf(1.0 - float(job["left"]) / maxf(0.01, _dig_time()), 0.0, 1.0)

func _dig_time() -> float:
	return float(ToolConfig.cfg().clay_dig_time)

func try_claim(who) -> bool:
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return false
	claimed_by = who
	return true

func release_claim(who) -> void:
	if claimed_by == who:
		claimed_by = null
	if not job.is_empty() and job.get("who") == who:
		job = {}

# --- Digging ----------------------------------------------------------------------------------------------------------------------------------------

# One press of E (held, so it comes again and again) with the shovel in the hands. "" or the reason it cannot be done.
func press_dig(who) -> String:
	if is_pit or clay_left <= 0:
		return ""
	var tool: StringName = ToolConfig.cfg().clay_tool
	if who.held_tool != tool:
		return needs_text()
	var block: String = who.worn_out_block(tool)
	if block != "":
		return block
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return "Someone is digging it."
	claimed_by = who
	if job.is_empty():
		job = {"who": who, "left": kept_left if kept_left > 0.0 else _dig_time(), "speed": 1.0, "grace": press_grace_seconds}
		kept_left = -1.0
	job["grace"] = press_grace_seconds
	job["speed"] = maxf(0.1, who.rest.efficiency())
	who._note_work(&"dig", self)
	who._play_action(&"dig", global_position)
	return ""

func _process(delta: float) -> void:
	if job.is_empty():
		return
	var who = job.get("who")
	var tool: StringName = ToolConfig.cfg().clay_tool
	if who == null or not is_instance_valid(who) or who.held_tool != tool:
		_stop()
		return
	job["grace"] = float(job["grace"]) - delta
	if float(job["grace"]) <= 0.0:
		_stop()
		return
	job["left"] = float(job["left"]) - delta * float(job["speed"])
	if float(job["left"]) <= 0.0:
		_finish_dig()

func _stop(keep: bool = true) -> void:
	var who = job.get("who")
	if keep and not job.is_empty() and float(job["left"]) < _dig_time() - 0.05:
		kept_left = float(job["left"])
	job = {}
	if claimed_by == who:
		claimed_by = null

# A dig in hand is always finished: the shovel wears clay_dig_wear units now it is done, and is only refused for the NEXT one.
func _finish_dig() -> void:
	var who = job.get("who")
	if who != null and is_instance_valid(who):
		who.wear_held(&"dig", int(ToolConfig.cfg().clay_dig_wear))
	_stop(false)
	kept_left = -1.0
	give_clay()

# One clay lies beside the cell; the last one turns the deposit into a pit.
func give_clay() -> Node2D:
	if is_pit or clay_left <= 0:
		return null
	clay_left -= 1
	clay_dug_total += 1
	ItemLedger.note_made(&"clay", 1)
	var made: Node2D = Items.spawn(&"clay", get_parent(), _spot_beside())
	WorkFx.spark(get_tree(), global_position + Vector2(0, -8))
	AudioManager.play("pickup", global_position)
	load("res://scripts/work_feedback.gd").completed(get_tree(), global_position + Vector2(0, -8))
	dug.emit(self, clay_left)
	if clay_left <= 0:
		_become_pit()
	return made

# Free ground beside the cell (the bank to the north first).
func _spot_beside() -> Vector2:
	var want: Vector2 = global_position + Vector2(SIDES[turn]) * 26.0
	var GP = load("res://scripts/ground_placement.gd")
	var spot: Vector2 = GP.find_free_ground_near(get_tree(), want, Vector2(14, 10), GP.MAP, 72.0)
	return want if spot == Vector2.INF else spot

func _become_pit() -> void:
	is_pit = true
	clay_left = 0
	job = {}
	claimed_by = null
	kept_left = -1.0
	_refresh()

# --- Saving -----------------------------------------------------------------------------------------------------------------------------------------

func save_state() -> Dictionary:
	return {"cell": [cell.x, cell.y], "left": clay_left, "pit": is_pit, "kept": kept_left}

func load_state(d: Dictionary) -> void:
	clay_left = int(d.get("left", clay_left))
	is_pit = bool(d.get("pit", false)) or clay_left <= 0
	kept_left = float(d.get("kept", -1.0))
	job = {}
	claimed_by = null
	if sprite != null:
		_refresh()
