extends Node2D

# THE FORGE: a hearth with an anvil (built from a "Forge" blueprint: 6 flat stones, 2 planks and 2 branches, set in assets/forge_type.tres, available from the start like the
# campfire). It does three things, all by hand or by the Smith (smith_jobs.gd):
#
#  REPAIR (hold E with a worn tool in the hands): restores the tool to 100 % over repair_time seconds (6) and consumes repair_ingots (1) iron ingot and repair_branches (2)
#    branches, found in the crates and the loose stacks near the forge (see stock()). Letting go of E before it is done starts it over; nothing is consumed until it is done.
#    "No iron" / "No fuel" say what is missing. Works on every tool that wears (tool_wear.gd), a held saw blade included.
#  MAKE (E with empty hands, or any hands: the panel): axe, hoe, sickle, hammer, pit saw blade, bucket and pickaxe from iron ingots (and planks); one item takes make_time
#    seconds (15) and the materials are taken when it starts. The new tool appears in a toolbox at 100 % (in the maker's hands when every box is full; never on the ground).
#    The pickaxe quarries the boulders (boulder.gd) and, later, mines ore.
#  THE QUEUE (the Smith's work): a list of {tool, count} in the panel; the Smith makes what is on it. "Repairs first / Queue first" says what he does first.
#
# ONE USER AT A TIME: claimed_by (try_claim / release_claim) and the running job (is_busy) are the claims; a second person is told "Someone is using it.".
# While it works the hearth glows and sparks fly; the picture is sprites/forge.png (a drawn placeholder when that file is missing). The worker's animation is the shared
# "smith" work (CharacterAnimator: the hammer's picture, with one warning, until the smith art is in the frames).
# THE ONE PLACE AN INGOT SOURCE IS ADDED: stock(&"iron_ingot") and take_stock(&"iron_ingot", n). Ingots come from ships (ship_manager.gd) and the starting stock for now; mining and
# smelting will add their own source in these two functions only.

signal repaired(who, kind: StringName)
signal made(kind: StringName)
signal smelted(who)

# Every iron ingot any forge has ever used up (the bug-bash balances the ingots of the world against this and the ships' supplies).
static var ingots_used_total: int = 0
# What the smelting has made and used in all (the bug-bash balances the iron of the world against these).
static var ingots_made_total: int = 0
static var ore_used_total: int = 0
static var fuel_used_total: int = 0
# What forging blooms has used and made (tier 2: the bug-bash balances the iron of the world against these).
static var blooms_used_total: int = 0
static var charcoal_used_total: int = 0
static var bloom_ingots_made_total: int = 0

const Items = preload("res://scripts/items.gd")
const ToolConfig = preload("res://scripts/tool_config.gd")
const WorkFx = preload("res://scripts/work_fx.gd")
const Logistics = preload("res://scripts/logistics.gd")
const PLACEHOLDER_ART: String = "res://sprites/forge.png"

@export var building_type: BuildingType
@export var repair_time: float = 6.0
@export var make_time: float = 15.0
@export var repair_ingots: int = 1
@export var repair_branches: int = 2
# Loose branches, planks and ingots count when they lie within this many px of the forge (crates and Storages anywhere count: they are "in storage").
@export var supply_radius_px: float = 300.0
# A held E keeps a repair going this long after each press.
@export var press_grace_seconds: float = 0.8
# FORGING A BLOOM (tier 2, hidden until star_mining): holding an iron bloom, hold E: bloom_forge_time seconds, 1 charcoal (charcoal_per_bloom) from the crates and the loose stacks near, a hammer
# from a toolbox that wears bloom_hammer_wear units, and ingots_per_bloom iron ingot(s) come out. The Forge panel has a "Forge bloom" row only after the unlock.
@export var bloom_forge_time: float = 8.0
@export var ingots_per_bloom: int = 1
@export var charcoal_per_bloom: int = 1
@export var bloom_hammer_wear: int = 2
# What each tool costs (tool -> {item: count}); the order of the panel is RECIPE_ORDER.
@export var recipes: Dictionary = {
	&"axe": {&"iron_ingot": 2, &"branch": 2},
	&"hoe": {&"iron_ingot": 2, &"branch": 2},
	&"sickle": {&"iron_ingot": 1, &"branch": 2},
	&"hammer": {&"iron_ingot": 1, &"branch": 2},
	&"saw_blade": {&"iron_ingot": 3},
	&"bucket": {&"iron_ingot": 1, &"plank": 2},
	&"pickaxe": {&"iron_ingot": 2, &"branch": 2},
}
const RECIPE_ORDER: Array[StringName] = [&"axe", &"hoe", &"sickle", &"hammer", &"saw_blade", &"bucket", &"pickaxe"]
const TOOL_NAMES: Dictionary = {&"saw_blade": "Pit saw blade", &"pickaxe": "Pickaxe"}
const ITEM_NAMES: Dictionary = {&"iron_ingot": ["iron ingot", "iron ingots"], &"plank": ["plank", "planks"], &"branch": ["branch", "branches"]}

# The one person using it (the player or a colonist), else null.
var claimed_by = null
# The running work: {"type": &"repair" / &"make", "kind", "who", "left", "total", "speed", "grace"}; empty when idle.
var job: Dictionary = {}
# The Smith's list: [{"kind": tool, "count": n}]; queue_first: he works it before the repairs.
var queue: Array = []
var queue_first: bool = false
# Tools made while every box was full and the maker's hands were busy: [{"kind", "dur"}] (taken with E).
var ready_tools: Array = []
var is_open: bool = false
var last_message: String = ""
# Where the last finished tool went: "toolbox", "hands" or "beside" (for the self-check and the bug-bash).
var last_made_where: String = ""

var _t: float = 0.0
var _spark_left: float = 0.0
var _said: Dictionary = {}

@onready var sprite: Sprite2D = $Sprite
@onready var glow: Sprite2D = $Glow

func _ready() -> void:
	add_to_group("forges")
	add_to_group("build_blockers")
	if sprite.texture == null:
		sprite.texture = load(PLACEHOLDER_ART) if ResourceLoader.exists(PLACEHOLDER_ART) else _placeholder()
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1, 1, 1, 1))
	gradient.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = gradient
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 48
	tex.height = 48
	glow.texture = tex
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	glow.material = mat
	glow.visible = false
	Ui.register_closable(Callable(self, "is_panel_open"), Callable(self, "close"), "the forge panel", Ui.TIER_PANEL)
	SpatialIndex.track(self)

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

func _exit_tree() -> void:
	if is_instance_valid(_root):
		_root.queue_free()

# A drawn stand-in for forge.png (a stone hearth with an anvil beside it) when the picture is missing.
func _placeholder() -> Texture2D:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for x in range(17, 42):
		for y in range(29, 45):
			img.set_pixel(x, y, Color("62606a"))
	for x in range(23, 36):
		img.set_pixel(x, 33, Color("e0561f"))
		img.set_pixel(x, 34, Color("f08a2c"))
	for x in range(11, 18):
		for y in range(36, 44):
			img.set_pixel(x, y, Color("3a3a44"))
	return ImageTexture.create_from_image(img)

func footprint_rect() -> Rect2:
	return Rect2(global_position + Vector2(-16, -32), Vector2(32, 32))

# Where someone stands to use it: just in front.
func interact_point() -> Vector2:
	return global_position + Vector2(0, -4)

func use_spot() -> Vector2:
	return global_position + Vector2(0, 9)

func hammer_spot_world() -> Vector2:
	return Logistics.beside_spot(global_position, Vector2(-22, 0))

# --- What it stocks ---------------------------------------------------------------------------------------------------------------------------------
# THE ONE PLACE the forge finds its materials (and where an ingot source is added later): loose ingots / branches / planks lying within supply_radius_px, ingots in any crate
# (a crate in a Storage's room is "in the Storage"), planks in any Storage. Nobody else's claim is touched (an item a Hauler is carrying is not counted).

func _loose(kind: StringName) -> Array:
	var out: Array = []
	for it in SpatialIndex.items(get_tree(), [kind]):
		if it.kind != kind or it.is_queued_for_deletion() or not it.visible:
			continue
		if it.get_parent() != null and it.get_parent().is_in_group("tables"):
			continue
		if it.has_meta(&"claimed_by") and it.get_meta(&"claimed_by") != null:
			continue
		if it.global_position.distance_to(global_position) <= supply_radius_px:
			out.append(it)
	out.sort_custom(func(a, b) -> bool: return a.global_position.distance_squared_to(global_position) < b.global_position.distance_squared_to(global_position))
	return out

func _piles() -> Array:
	return get_tree().get_nodes_in_group("plank_piles").filter(func(p) -> bool: return p.available() > 0 and p.global_position.distance_to(global_position) <= supply_radius_px)

func stock(kind: StringName) -> int:
	var n: int = 0
	match kind:
		&"iron_ingot":
			n += _loose(kind).size()
			for crate in get_tree().get_nodes_in_group("crates"):
				n += crate.count_of(kind)
		&"branch":
			n += _loose(kind).size()
		&"iron_ore", &"charcoal", &"bloom":
			n += _loose(kind).size()
			for crate in get_tree().get_nodes_in_group("crates"):
				n += crate.count_of(kind)
		&"plank":
			for p in _piles():
				n += p.available()
			for s in get_tree().get_nodes_in_group("storages"):
				n += int(s.planks_stored)
	return n

# Takes `n` of a kind (all or nothing). The loose ones nearest the forge go first, then the crates, then the Storages.
func take_stock(kind: StringName, n: int) -> bool:
	if n <= 0:
		return true
	if stock(kind) < n:
		return false
	var left: int = n
	if kind == &"iron_ingot":
		ingots_used_total += n
	if kind == &"plank":
		for p in _piles():
			while left > 0 and p.available() > 0:
				p.take_free()
				left -= 1
		for s in get_tree().get_nodes_in_group("storages"):
			while left > 0 and int(s.planks_stored) > 0:
				s.planks_stored -= 1
				left -= 1
		return left == 0
	for it in _loose(kind):
		if left <= 0:
			break
		it.remove_from_group("ground_items")
		it.queue_free()
		left -= 1
	if kind == &"iron_ingot" or kind == &"iron_ore" or kind == &"charcoal" or kind == &"bloom":
		for crate in get_tree().get_nodes_in_group("crates"):
			if left > 0:
				left -= crate.take_item(kind, left)
	return left == 0

func _shortage(needs: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for kind in needs:
		var have: int = stock(kind)
		if have < int(needs[kind]):
			out[kind] = int(needs[kind]) - have
	return out

static func amount_text(kind: StringName, n: int) -> String:
	var names: Array = ITEM_NAMES.get(kind, [String(kind), String(kind) + "s"])
	return "%d %s" % [n, names[0] if n == 1 else names[1]]

static func needs_text(needs: Dictionary) -> String:
	var parts: Array[String] = []
	for kind in needs:
		parts.append(amount_text(kind, int(needs[kind])))
	return ", ".join(parts)

func repair_needs() -> Dictionary:
	return {&"iron_ingot": repair_ingots, &"branch": repair_branches}

func recipe_of(kind: StringName) -> Dictionary:
	return recipes.get(kind, {})

# Why a repair cannot start now ("" = it can): the first thing missing.
func repair_block() -> String:
	var lack: Dictionary = _shortage(repair_needs())
	if lack.has(&"iron_ingot"):
		return "No iron"
	if lack.has(&"branch"):
		return "No fuel"
	return ""

# A toolbox that can take a new tool (the places of the tools lent out are kept for them to come back to).
func _box_with_room(kind: StringName) -> Node2D:
	for box in get_tree().get_nodes_in_group("toolboxes"):
		if not box.is_carried() and box.accepts_kind(kind) and box.spare_slots() > 0:
			return box
	return null

# Why a tool cannot be made now: "Needs 2 iron ingots", "The toolbox is full." ("" = it can). With every toolbox full only the player, with free hands, may (it comes into his hands).
func make_block(kind: StringName, who = null) -> String:
	if not recipes.has(kind):
		return "The forge cannot make that."
	var lack: Dictionary = _shortage(recipe_of(kind))
	if not lack.is_empty():
		return "Needs %s" % needs_text(lack)
	# (a recipe that uses planks keeps the pit saw's planks: see PlankGuard)
	if PlankGuard.blocks(get_tree(), int(recipe_of(kind).get(&"plank", 0))):
		return PlankGuard.TEXT
	if _box_with_room(kind) == null:
		var hands = _hands_of(who)
		if who == null or not is_instance_valid(who) or not who.is_in_group("player") or hands == null or not hands.is_empty():
			return "The toolbox is full."
	return ""

# --- Claims: one user at a time ---------------------------------------------------------------------------------------------------------------------

func is_busy() -> bool:
	return not job.is_empty()

func try_claim(who) -> bool:
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return false
	if is_busy() and job.get("who") != who and (job["type"] == &"repair" or _hand_work()):
		return false
	claimed_by = who
	return true

func release_claim(who) -> void:
	if claimed_by == who:
		claimed_by = null
	# (a repair is the holder's own: he goes, it stops; a make or a smelt from the panel carries on by itself)
	if is_busy() and (job["type"] == &"repair" or _hand_work()) and job.get("who") == who:
		job = {}

# The running job is a smelt or a bloom forged by hand (the holder's own: he goes, it stops).
func _hand_work() -> bool:
	return is_busy() and bool(job.get("hand", false)) and (job["type"] == &"smelt" or job["type"] == &"bloom")

func user_name() -> String:
	if claimed_by != null and is_instance_valid(claimed_by) and "display_name" in claimed_by:
		return String(claimed_by.display_name)
	return "someone"

# --- Who holds what ---------------------------------------------------------------------------------------------------------------------------------

func _hands_of(who):
	if who == null or not is_instance_valid(who):
		return null
	if who.is_in_group("player"):
		return who.hands
	return who.order_ai.hands

# The tool in the person's hands that the forge could mend (&"" for none).
func held_kind(who) -> StringName:
	var hands = _hands_of(who)
	if hands == null:
		return &""
	if who.is_in_group("player"):
		if who.carrying_blade:
			return &"saw_blade"
		return who.held_tool
	return hands.tool()

func can_repair_held(who) -> bool:
	var kind: StringName = held_kind(who)
	if kind == &"" or not ToolWear.tracks(kind):
		return false
	return ToolWear.norm(kind, _hands_of(who).durability) < ToolWear.max_of(kind)

# --- Repairing ---------------------------------------------------------------------------------------------------------------------------------------

# One press of E (the player holds E, so this comes again and again) or one frame of a colonist at work (`speed` = his efficiency): starts the repair, or keeps it going.
# "" or the reason it cannot be done.
func press_repair(who, speed: float = -1.0) -> String:
	var kind: StringName = held_kind(who)
	if kind == &"" or not ToolWear.tracks(kind):
		return "Hold a worn tool to mend it."
	if not can_repair_held(who):
		return "It is as good as new."
	if is_busy() and job.get("who") != who:
		return "Someone is using it."
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return "Someone is using it."
	if is_busy() and job["type"] == &"make":
		return "The forge is making a tool."
	var block: String = repair_block()
	if block != "":
		return block
	var spd: float = speed
	if spd < 0.0:
		spd = who.rest.efficiency() if who.is_in_group("player") else 1.0
	if not is_busy():
		claimed_by = who
		job = {"type": &"repair", "kind": kind, "who": who, "left": repair_time, "total": repair_time, "speed": spd, "grace": press_grace_seconds}
	job["grace"] = press_grace_seconds
	job["speed"] = maxf(0.1, spd)
	if who.is_in_group("player"):
		# (Assist: a colonist who helps the player copies this - he mends or makes the next tool)
		who._note_work(&"smith", self)
		who._play_action(&"smith", global_position)
	return ""

# --- Smelting iron ore ----------------------------------------------------------------------------------------------------------------------------------

# THE ONE PLACE AN ORE-TO-INGOT SOURCE IS DEFINED: what one smelt takes, gives and how long it takes. The panel, E with ore in the hands and the Smith all ask this; a better smelter (a
# bloomery) is an upgrade that changes this function (and fuel_stock / take_fuel / stock(&"iron_ore") if it uses other things), nothing else.
func smelt_recipe() -> Dictionary:
	var c: Resource = ToolConfig.cfg()
	return {"ore": int(c.ore_per_ingot), "fuel": int(c.fuel_per_ingot), "time": float(c.smelt_time), "ingots": int(c.ingots_per_smelt)}

# Fuel in branches' worth: the loose branches near the forge, and the logs in the Storages (a log counts as log_fuel_value branches).
func fuel_stock() -> int:
	var n: int = stock(&"branch")
	for s in get_tree().get_nodes_in_group("storages"):
		n += int(s.logs_stored) * int(ToolConfig.cfg().log_fuel_value)
	return n

# Uses `need` branches' worth: the branches first, then logs from a Storage (a log may be worth more than is wanted: the rest is lost). True when it all could be taken.
func take_fuel(need: int) -> bool:
	if fuel_stock() < need:
		return false
	var left: int = need
	var branches: int = mini(stock(&"branch"), left)
	if branches > 0:
		take_stock(&"branch", branches)
		left -= branches
	var value: int = maxi(1, int(ToolConfig.cfg().log_fuel_value))
	for s in get_tree().get_nodes_in_group("storages"):
		while left > 0 and int(s.logs_stored) > 0:
			s.take_log()
			left -= value
	fuel_used_total += need
	return left <= 0

# "" when a smelt can be started with `held_ore` ore already in the hands, else what is missing: "Needs 2 iron ore", "Needs fuel", or both.
func smelt_block(held_ore: int = 0) -> String:
	var r: Dictionary = smelt_recipe()
	var need_ore: int = maxi(0, int(r["ore"]) - held_ore)
	var ore_short: bool = stock(&"iron_ore") < need_ore
	var fuel_short: bool = fuel_stock() < int(r["fuel"])
	if ore_short and fuel_short:
		return "Needs %d iron ore and fuel" % int(r["ore"])
	if ore_short:
		return "Needs %d iron ore" % int(r["ore"])
	if fuel_short:
		return "Needs fuel"
	return ""

# The same words said again within a few seconds are a blank (a held E, the panel's button and the Smith do not repeat a message): the HUD shows nothing for a blank.
func _said_once(text: String, who = null) -> String:
	var now_ms: int = Time.get_ticks_msec()
	if text == _smelt_said_text and now_ms < _smelt_said_until:
		return " "
	_smelt_said_text = text
	_smelt_said_until = now_ms + 4000
	last_message = text
	if who != null and is_instance_valid(who) and who.is_in_group("player"):
		var hud: Node = get_tree().get_first_node_in_group("hud")
		if hud != null:
			hud.say(text)
	return text

var _smelt_said_text: String = ""
var _smelt_said_until: int = 0

func holds_ore(who) -> bool:
	return who != null and is_instance_valid(who) and who.is_in_group("player") and who.held_tool == &"iron_ore"

# One press of E (held, so it comes again and again) with iron ore in the hands: that ore and the rest from the crates and stacks near make one ingot. "" or what is missing.
func press_smelt(who, speed: float = -1.0) -> String:
	if not holds_ore(who):
		return "Hold iron ore to smelt it."
	if is_busy() and job.get("who") != who:
		return "Someone is using it."
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return "Someone is using it."
	if is_busy() and job["type"] != &"smelt":
		return "The forge is busy."
	var block: String = smelt_block(1)
	if block != "":
		return _said_once(block, null)
	var spd: float = speed if speed >= 0.0 else who.rest.efficiency()
	if not is_busy():
		claimed_by = who
		var t: float = float(smelt_recipe()["time"])
		job = {"type": &"smelt", "kind": &"iron_ingot", "who": who, "left": t, "total": t, "speed": spd, "grace": press_grace_seconds, "hand": true, "batch": 0}
	job["grace"] = press_grace_seconds
	job["speed"] = maxf(0.1, spd)
	who._note_work(&"smelt", self)
	who._play_action(&"smelt", global_position)
	return ""

# The panel (and the Smith): starts `count` smelts that run by themselves, one after the other, until done or out of ore or fuel. "" or what is missing.
func start_smelt(who = null, speed: float = 1.0, count: int = 1) -> String:
	if is_busy():
		return "The forge is busy."
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return "Someone is using it."
	var block: String = smelt_block()
	if block != "":
		return _said_once(block, who)
	var t: float = float(smelt_recipe()["time"]) / maxf(0.1, speed)
	job = {"type": &"smelt", "kind": &"iron_ingot", "who": who, "left": t, "total": t, "speed": 1.0, "grace": 999.0, "hand": false, "batch": clampi(count, 1, int(ToolConfig.cfg().smelt_max_count)) - 1, "pace": speed}
	if who != null and is_instance_valid(who) and who.is_in_group("player"):
		who._note_work(&"smelt", self)
	return ""

# The smelt is done: the ore and the fuel are used now (checked again: nothing is used if somebody took them meanwhile), the ingot lies beside the forge (or is in the hands of the
# player who smelted with ore in them and who stands by it with empty hands). A batch goes on with the next.
func _complete_smelt(finished: Dictionary) -> void:
	var who = finished.get("who")
	var hand: bool = bool(finished.get("hand", false))
	var r: Dictionary = smelt_recipe()
	var held: int = 1 if hand and holds_ore(who) else 0
	if hand and held == 0:
		return
	var block: String = smelt_block(held)
	if block != "":
		_said_once(block, who)
		if claimed_by == who:
			claimed_by = null
		return
	if held > 0:
		who.hands.clear()
	take_stock(&"iron_ore", int(r["ore"]) - held)
	ore_used_total += int(r["ore"])
	take_fuel(int(r["fuel"]))
	for i in int(r["ingots"]):
		var into_hand: bool = who != null and is_instance_valid(who) and who.is_in_group("player") and who.global_position.distance_to(global_position) < 90.0 and who.hands.is_empty() and i == 0
		if into_hand:
			who.hands.pick_up(&"iron_ingot", 1, false)
		else:
			Items.spawn(&"iron_ingot", get_parent(), use_spot() + Vector2(-8.0 + float(i) * 12.0, 8.0))
		ingots_made_total += 1
	if claimed_by == who and who != null and is_instance_valid(who) and who.is_in_group("player"):
		claimed_by = null
	load("res://scripts/work_feedback.gd").completed(get_tree(), global_position + Vector2(0, -14))
	_said_once("Iron ingot smelted", who)
	smelted.emit(who)
	var left: int = int(finished.get("batch", 0))
	if left > 0 and not hand and smelt_block() == "":
		var t: float = float(r["time"]) / maxf(0.1, float(finished.get("pace", 1.0)))
		job = {"type": &"smelt", "kind": &"iron_ingot", "who": who, "left": t, "total": t, "speed": 1.0, "grace": 999.0, "hand": false, "batch": left - 1, "pace": finished.get("pace", 1.0)}
	elif left > 0 and not hand:
		_said_once(smelt_block(), who)

# A colonist at work keeps the repair going this frame.
func hold(who, speed: float) -> void:
	if is_busy() and job.get("who") == who:
		job["grace"] = press_grace_seconds
		job["speed"] = maxf(0.1, speed)

# The progress of the running work, 0 .. 1.
func progress() -> float:
	if job.is_empty():
		return 0.0
	return clampf(1.0 - float(job["left"]) / maxf(0.01, float(job["total"])), 0.0, 1.0)

# --- Forging a bloom (tier 2: hidden until the Mining star is returned home) ---------------------------------------------------------------------------

func bloom_available() -> bool:
	return Unlocks.is_unlocked("star_mining")

func holds_bloom(who) -> bool:
	return bloom_available() and who != null and is_instance_valid(who) and who.is_in_group("player") and who.held_tool == &"bloom"

# A toolbox with a hammer fit to use (not at the repair line) within the tool-fetch radius, else null.
func hammer_box() -> Node2D:
	var radius: float = float(ToolConfig.cfg().tool_fetch_radius_px)
	for box in get_tree().get_nodes_in_group("toolboxes"):
		if not box.is_carried() and box.global_position.distance_to(global_position) <= radius and box.best_index(&"hammer") >= 0:
			return box
	return null

func _hammer_worn_only() -> bool:
	for box in get_tree().get_nodes_in_group("toolboxes"):
		if not box.is_carried() and box.only_worn(&"hammer"):
			return true
	return false

# "" when a bloom can be forged now with `held` bloom(s) already in the hands, else what is missing: "Needs an iron bloom", "Needs charcoal", "Needs a hammer".
func bloom_block(held: int = 0) -> String:
	if stock(&"bloom") + held < 1:
		return "Needs an iron bloom"
	if stock(&"charcoal") < charcoal_per_bloom:
		return "Needs charcoal"
	if hammer_box() == null:
		return "Mend the hammer first" if _hammer_worn_only() else "Needs a hammer"
	return ""

# One press of E (held, so it comes again and again) with an iron bloom in the hands: the bloom, 1 charcoal and a toolbox hammer make 1 ingot after bloom_forge_time. "" or what is missing.
func press_bloom(who, speed: float = -1.0) -> String:
	if not bloom_available():
		return ""
	if not holds_bloom(who):
		return "Hold an iron bloom to forge it."
	if is_busy() and job.get("who") != who:
		return "Someone is using it."
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return "Someone is using it."
	if is_busy() and job["type"] != &"bloom":
		return "The forge is busy."
	var block: String = bloom_block(1)
	if block != "":
		return _said_once(block, null)
	var spd: float = speed if speed >= 0.0 else who.rest.efficiency()
	if not is_busy():
		claimed_by = who
		job = {"type": &"bloom", "kind": &"iron_ingot", "who": who, "left": bloom_forge_time, "total": bloom_forge_time, "speed": spd, "grace": press_grace_seconds, "hand": true, "batch": 0}
	job["grace"] = press_grace_seconds
	job["speed"] = maxf(0.1, spd)
	who._note_work(&"forge", self)
	who._play_action(&"forge", global_position)
	return ""

# The panel's "Forge bloom" row: one bloom from the crates and the stacks near makes one ingot by itself. "" or what is missing.
func start_bloom_forge(who = null, speed: float = 1.0) -> String:
	if not bloom_available():
		return ""
	if is_busy():
		return "The forge is busy."
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return "Someone is using it."
	var block: String = bloom_block(0)
	if block != "":
		return _said_once(block, who)
	var t: float = bloom_forge_time / maxf(0.1, speed)
	job = {"type": &"bloom", "kind": &"iron_ingot", "who": who, "left": t, "total": t, "speed": 1.0, "grace": 999.0, "hand": false, "batch": 0}
	return ""

# The hammer wears when the bloom is done (a stack is split: one hammer, one entry).
func _wear_hammer(box: Node2D) -> void:
	var idx: int = box.best_index(&"hammer")
	if idx < 0:
		return
	var e: Dictionary = box.contents[idx]
	var worn: int = ToolWear.worn(&"hammer", int(e["dur"]), bloom_hammer_wear)
	if int(e["count"]) > 1:
		e["count"] = int(e["count"]) - 1
		var one: Dictionary = e.duplicate()
		one["count"] = 1
		one["dur"] = worn
		box.contents.append(one)
	else:
		e["dur"] = worn
	if box.has_method("_refresh"):
		box._refresh()

# The bloom is forged: the bloom (the one in his hands, or one from the stock), the charcoal and the hammer's wear are used now (checked again: nothing is used if somebody took them meanwhile),
# the ingot(s) lie beside the forge or come into the player's free hands.
func _complete_bloom(finished: Dictionary) -> void:
	var who = finished.get("who")
	var hand: bool = bool(finished.get("hand", false))
	var held: int = 1 if hand and holds_bloom(who) else 0
	if hand and held == 0:
		return
	var block: String = bloom_block(held)
	var box: Node2D = hammer_box()
	if block != "" or box == null:
		_said_once(block if block != "" else "Needs a hammer", who)
		if claimed_by == who:
			claimed_by = null
		return
	if held > 0:
		who.hands.clear()
	else:
		take_stock(&"bloom", 1)
	blooms_used_total += 1
	ItemLedger.note_used(&"bloom", 1)
	take_stock(&"charcoal", charcoal_per_bloom)
	charcoal_used_total += charcoal_per_bloom
	ItemLedger.note_used(&"charcoal", charcoal_per_bloom)
	_wear_hammer(box)
	for i in ingots_per_bloom:
		var into_hand: bool = who != null and is_instance_valid(who) and who.is_in_group("player") and who.global_position.distance_to(global_position) < 90.0 and who.hands.is_empty() and i == 0
		if into_hand:
			who.hands.pick_up(&"iron_ingot", 1, false)
		else:
			Items.spawn(&"iron_ingot", get_parent(), use_spot() + Vector2(-8.0 + float(i) * 12.0, 8.0))
		ingots_made_total += 1
		bloom_ingots_made_total += 1
		ItemLedger.note_made(&"iron_ingot", 1)
	if claimed_by == who and who != null and is_instance_valid(who) and who.is_in_group("player"):
		claimed_by = null
	load("res://scripts/work_feedback.gd").completed(get_tree(), global_position + Vector2(0, -14))
	_said_once("Iron ingot forged", who)

# --- Making ---------------------------------------------------------------------------------------------------------------------------------------------

# Starts making one tool (the panel, or the Smith for the queue): the materials are taken now, and it is ready in make_time seconds (divided by `speed`). `who` is the maker
# (the tool goes into his hands when every toolbox is full). "" or the reason it did not start.
func start_make(kind: StringName, who = null, speed: float = 1.0) -> String:
	if is_busy():
		return "The forge is busy."
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return "Someone is using it."
	var block: String = make_block(kind, who)
	if block != "":
		return block
	for item in recipe_of(kind):
		take_stock(item, int(recipe_of(kind)[item]))
	var total: float = make_time / maxf(0.1, speed)
	job = {"type": &"make", "kind": kind, "who": who, "left": total, "total": total, "speed": 1.0, "grace": 999.0}
	if who != null and is_instance_valid(who) and who.is_in_group("player"):
		who._note_work(&"smith", self)
	return ""

func _process(delta: float) -> void:
	_t += delta
	if not job.is_empty():
		_tick_job(delta)
	_update_look(delta)
	if is_open:
		_panel_upkeep(delta)

func _tick_job(delta: float) -> void:
	var who = job.get("who")
	if job["type"] == &"bloom" and bool(job.get("hand", false)):
		# (the bloom is still in his hands and he still holds E: let go and it starts over)
		if not holds_bloom(who):
			_end_job_cancelled()
			return
		job["grace"] = float(job["grace"]) - delta
		if float(job["grace"]) <= 0.0:
			_end_job_cancelled()
			return
	if job["type"] == &"smelt" and bool(job.get("hand", false)):
		# (the ore is still in his hands and he still holds E, as with a repair: let go and it starts over)
		if not holds_ore(who):
			_end_job_cancelled()
			return
		job["grace"] = float(job["grace"]) - delta
		if float(job["grace"]) <= 0.0:
			_end_job_cancelled()
			return
	if job["type"] == &"repair":
		if who == null or not is_instance_valid(who) or held_kind(who) != job["kind"]:
			_end_job_cancelled()
			return
		job["grace"] = float(job["grace"]) - delta
		if float(job["grace"]) <= 0.0:
			# (the presses stopped: it starts over)
			_end_job_cancelled()
			return
	job["left"] = float(job["left"]) - delta * float(job["speed"])
	_spark_left -= delta
	if _spark_left <= 0.0:
		_spark_left = 0.35
		WorkFx.spark(get_tree(), global_position + Vector2(4, -12))
		AudioManager.play("hammer_hit", global_position, 1.0, -6.0)
	if float(job["left"]) <= 0.0:
		_complete()

func _end_job_cancelled() -> void:
	var who = job.get("who")
	job = {}
	if claimed_by == who and who != null and is_instance_valid(who) and who.is_in_group("player"):
		claimed_by = null

func _complete() -> void:
	var finished: Dictionary = job
	job = {}
	var who = finished.get("who")
	var kind: StringName = finished["kind"]
	if finished["type"] == &"smelt":
		_complete_smelt(finished)
		return
	if finished["type"] == &"bloom":
		_complete_bloom(finished)
		return
	if finished["type"] == &"repair":
		var hands = _hands_of(who)
		if hands == null or held_kind(who) != kind:
			return
		# (the materials are taken now: if somebody used them up meanwhile it says so and nothing is mended)
		var block: String = repair_block()
		if block != "":
			_say(block, who)
			return
		for item in repair_needs():
			take_stock(item, int(repair_needs()[item]))
		hands.durability = ToolWear.max_of(kind)
		if claimed_by == who and who.is_in_group("player"):
			claimed_by = null
		load("res://scripts/work_feedback.gd").completed(get_tree(), global_position + Vector2(0, -14))
		_say("%s repaired" % ToolWear.capital(kind), who)
		repaired.emit(who, kind)
	else:
		last_made_where = _deliver_made(kind, who)
		made.emit(kind)

# A FINISHED TOOL IS NEVER LOST: it appears in a toolbox at 100 % ("Axe made"); with every box full it comes into the maker's hands if they are free; if both fail it is put down BESIDE
# THE FORGE (the saw blade as the pit saw's loose blade, the others as loose tools). Every one of the three says what it did (printed as well), and returns where it went.
func _deliver_made(kind: StringName, who) -> String:
	# (a new tool is a new one in the world: the held-item guard that counts every tool starts counting again from here)
	var guard: Node = get_tree().get_first_node_in_group("held_item_guard")
	if guard != null:
		guard.rebase()
	var label: String = TOOL_NAMES.get(kind, ToolWear.capital(kind))
	var home: Node2D = _box_with_room(kind)
	if home != null and home.add_item(kind, 0, -1):
		AudioManager.play("drop", home.global_position)
		_say("%s made" % label, who)
		print("FORGE made %s: into a toolbox (%d entries now)" % [kind, home.contents.size()])
		return "toolbox"
	var hands = _hands_of(who)
	if hands != null and hands.is_empty():
		if who.is_in_group("player"):
			if kind == &"saw_blade":
				who.carrying_blade = true
			else:
				who.held_tool = kind
			who.hands.durability = -1
		else:
			hands.pick_up(kind, 1, true, -1)
		_say("%s made: in your hands" % label, who)
		print("FORGE made %s: into the hands (no toolbox with room)" % kind)
		return "hands"
	var PlankPiles = load("res://scripts/plank_piles.gd")
	var GP = load("res://scripts/ground_placement.gd")
	var spot: Vector2 = GP.find_free_ground_near(get_tree(), global_position + Vector2(0, 16), Vector2(14, 10), GP.MAP, 96.0)
	if spot == Vector2.INF:
		spot = global_position + Vector2(0, 16)
	if kind == &"saw_blade":
		PlankPiles.spawn_blade(get_parent(), spot)
	elif Items.is_item(kind):
		Items.spawn(kind, get_parent(), spot, 0, -1)
	else:
		PlankPiles.spawn_tool(kind, get_parent(), spot, -1)
	_say("%s made: it lies beside the forge" % label, who)
	print("FORGE made %s: beside the forge (no toolbox room, hands busy)" % kind)
	return "beside"

# E with free hands takes a tool that waited (false when there is none).
func take_ready(who) -> bool:
	var hands = _hands_of(who)
	if ready_tools.is_empty() or hands == null or not hands.is_empty():
		return false
	var t: Dictionary = ready_tools.pop_front()
	if who.is_in_group("player"):
		if t["kind"] == &"saw_blade":
			who.carrying_blade = true
		else:
			who.held_tool = t["kind"]
		who.hands.durability = int(t["dur"])
	else:
		hands.pick_up(t["kind"], 1, true, int(t["dur"]))
	return true

func _say(text: String, who = null) -> void:
	last_message = text
	if who != null and is_instance_valid(who) and who.is_in_group("player"):
		var hud: Node = get_tree().get_first_node_in_group("hud")
		if hud != null:
			hud.say(text)

# --- The queue ---------------------------------------------------------------------------------------------------------------------------------------

func queue_add(kind: StringName, n: int = 1) -> void:
	if not recipes.has(kind) or n <= 0:
		return
	for entry in queue:
		if entry["kind"] == kind:
			entry["count"] = int(entry["count"]) + n
			return
	queue.append({"kind": kind, "count": n})

func queue_remove(index: int, all: bool = true) -> void:
	if index < 0 or index >= queue.size():
		return
	if all or int(queue[index]["count"]) <= 1:
		queue.remove_at(index)
	else:
		queue[index]["count"] = int(queue[index]["count"]) - 1

func queue_total() -> int:
	var n: int = 0
	for entry in queue:
		n += int(entry["count"])
	return n

# The first entry the forge can make now (its materials are here), -1 when none (or the queue is empty).
func queue_next() -> int:
	for i in queue.size():
		if make_block(queue[i]["kind"]) == "":
			return i
	return -1

# One of the entry has been started: it is ticked off (the entry goes at 0).
func queue_started(index: int) -> void:
	queue_remove(index, false)

# --- Saving and loading (the game has no save slot yet: this is the data it will store) -----------------------------------------------------------------

func save_state() -> Dictionary:
	var running: Dictionary = {}
	if is_busy() and job["type"] == &"make":
		running = {"kind": String(job["kind"]), "left": float(job["left"]), "total": float(job["total"])}
	return {
		"queue": queue.map(func(e) -> Dictionary: return {"kind": String(e["kind"]), "count": int(e["count"])}),
		"queue_first": queue_first,
		"ready": ready_tools.map(func(t) -> Dictionary: return {"kind": String(t["kind"]), "dur": int(t["dur"])}),
		"making": running,
	}

func load_state(d: Dictionary) -> void:
	queue.clear()
	for e in d.get("queue", []):
		queue.append({"kind": Items.canonical(StringName(e["kind"])), "count": int(e["count"])})
	queue_first = bool(d.get("queue_first", false))
	ready_tools.clear()
	for t in d.get("ready", []):
		ready_tools.append({"kind": Items.canonical(StringName(t["kind"])), "dur": int(t["dur"])})
	job = {}
	var m: Dictionary = d.get("making", {})
	if not m.is_empty():
		job = {"type": &"make", "kind": Items.canonical(StringName(m["kind"])), "who": null, "left": float(m["left"]), "total": float(m["total"]), "speed": 1.0, "grace": 999.0}

# --- Looks -------------------------------------------------------------------------------------------------------------------------------------------

func _update_look(_delta: float) -> void:
	var on: bool = not job.is_empty()
	glow.visible = on
	if on:
		glow.position = Vector2(4, -11)
		glow.modulate = Color(1.0, 0.55, 0.22, 0.6 + 0.12 * sin(_t * 11.0))

# The hover line: "Forge", "Forge: mending the axe (40%)", "Forge: making a hoe (9 s)".
func readout() -> String:
	var text: String = "Forge"
	if is_busy():
		var name_text: String = ToolWear.plain_name(job["kind"])
		if job["type"] == &"bloom":
			text = ("Forge: forging an iron bloom (%d s)" if bloom_available() else "Forge: working (%d s)") % int(ceil(float(job["left"])))
		elif job["type"] == &"smelt":
			text = "Forge: smelting iron ore (%d s)" % int(ceil(float(job["left"])))
		elif job["type"] == &"repair":
			text = "Forge: mending the %s (%d%%)" % [name_text, int(progress() * 100.0)]
		else:
			text = "Forge: making %s (%d s)" % ["a " + name_text, int(ceil(float(job["left"])))]
	if not ready_tools.is_empty():
		text += " (%d ready)" % ready_tools.size()
	return text

# What the Smith (and the hover) says it is doing: "Mending the axe".
func work_text() -> String:
	if not is_busy():
		return ""
	if job["type"] == &"bloom":
		return "Forging an iron bloom" if bloom_available() else "Working"
	if job["type"] == &"smelt":
		return "Smelting iron ore"
	return ("Mending the %s" if job["type"] == &"repair" else "Making a %s") % ToolWear.plain_name(job["kind"])

# --- The panel (screen-space pixel UI, the toolbox's theme) -----------------------------------------------------------------------------------------------

@export var close_distance_px: float = 110.0
var _root: Control = null
var _panel: PanelContainer = null
var _scroll: ScrollContainer
var _body: VBoxContainer
var _supply_label: Label = null
var _smelt_cost: Label = null
var _smelt_count_label: Label = null
var _smelt_button: Button = null
var _smelt_count: int = 1
var _status_label: Label = null
var _queue_box: VBoxContainer = null
var _toggle_button: Button = null
var _rows: Dictionary = {}
var _queue_sig: String = ""
var _upkeep: float = 0.0
# The "Forge bloom" row exists only after the Mining star is unlocked (Unlocks.hides_row): whether this panel was built with it, its widgets, and how long it has been in view.
var _bloom_row_shown: bool = false
var _bloom_cost: Label = null
var _bloom_button: Button = null
var _bloom_new: Label = null
var _bloom_seen_t: float = 0.0

var _click_outside: PanelClickOutside = null

# The open panel in window pixels (for the click-outside helper).
func screen_rects() -> Array:
	return [Rect2(_panel.position, _panel.size)] if is_instance_valid(_panel) else []

func is_panel_open() -> bool:
	return is_open

func open_for(_who) -> void:
	if is_open:
		return
	is_open = true
	AudioManager.play("toolbox_open", global_position)
	_build_panel()

func close() -> void:
	if not is_open:
		return
	is_open = false
	if is_instance_valid(_click_outside):
		_click_outside.queue_free()
	_click_outside = null
	if is_instance_valid(_root):
		_root.queue_free()
	_root = null
	_panel = null
	_rows.clear()
	_queue_sig = ""

func _name_of(kind: StringName) -> String:
	return TOOL_NAMES.get(kind, ToolWear.capital(kind))

func _icon_of(kind: StringName) -> Texture2D:
	var tex: Texture2D = null
	if kind == &"saw_blade":
		tex = load("res://sprites/saw_blade.png")
	elif Items.is_item(kind):
		tex = Items.texture(kind)
	elif ResourceLoader.exists("res://sprites/%s.png" % kind):
		tex = load("res://sprites/%s.png" % kind)
	if tex == null:
		return null
	var used: Rect2i = tex.get_image().get_used_rect()
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = Rect2(used)
	return atlas

func _button(text: String, width: float = 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(Ui.px(width), Ui.px(30))
	Ui.decorate_button(b)
	return b

func _small(text: String, dim: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", Ui.font_size("small"))
	if dim:
		l.theme_type_variation = &"DimLabel"
	return l

func _build_panel() -> void:
	if is_instance_valid(_root):
		_root.queue_free()
	_root = Control.new()
	_root.name = "ForgePanel"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Ui.menu_root.add_child(_root)
	# a click outside the panel closes it (the shared helper: the world's click is eaten, a HUD button still gets its own)
	if is_instance_valid(_click_outside):
		_click_outside.queue_free()
	_click_outside = PanelClickOutside.attach(self, Callable(self, "is_panel_open"), Callable(self, "screen_rects"), Callable(self, "close"))
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"DarkPanel"
	_root.add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", Ui.px(3))
	_panel.add_child(column)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", Ui.px(6))
	column.add_child(top)
	var banner := PanelContainer.new()
	banner.theme_type_variation = &"Banner"
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(banner)
	var title := Label.new()
	title.text = "Forge"
	title.theme_type_variation = &"HeadingLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_child(title)
	var x_button := _button("X", 40)
	x_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	x_button.pressed.connect(close)
	top.add_child(x_button)
	# (everything under the title scrolls when the window is too small for it: Ui.fit_scroll)
	_scroll = ScrollContainer.new()
	column.add_child(_scroll)
	column = VBoxContainer.new()
	column.add_theme_constant_override("separation", Ui.px(3))
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(column)
	_body = column
	_supply_label = _small("")
	_supply_label.theme_type_variation = &"BrassLabel"
	column.add_child(_supply_label)
	column.add_child(_small("Hold a worn tool and hold E to mend it (%s)." % needs_text(repair_needs()), true))
	# the Smelt row: the recipe, what is missing (in red), a count of 1 .. smelt_max_count that repeats until done or out of ore or fuel
	var smelt_row := HBoxContainer.new()
	smelt_row.add_theme_constant_override("separation", Ui.px(6))
	column.add_child(smelt_row)
	var smelt_holder := Control.new()
	smelt_holder.custom_minimum_size = Vector2(Ui.px(36), Ui.px(30))
	smelt_row.add_child(smelt_holder)
	var smelt_icon := TextureRect.new()
	smelt_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	smelt_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	smelt_icon.stretch_mode = TextureRect.STRETCH_SCALE
	var ore_tex: Texture2D = _icon_of(&"iron_ore")
	smelt_icon.texture = ore_tex
	if ore_tex != null:
		var smelt_factor: float = float(maxi(1, floori(minf(smelt_holder.custom_minimum_size.x / ore_tex.get_width(), smelt_holder.custom_minimum_size.y / ore_tex.get_height()))))
		smelt_icon.size = ore_tex.get_size() * smelt_factor
		smelt_icon.position = ((smelt_holder.custom_minimum_size - smelt_icon.size) * 0.5).round()
	smelt_holder.add_child(smelt_icon)
	var smelt_text := VBoxContainer.new()
	smelt_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	smelt_text.add_theme_constant_override("separation", 0)
	smelt_row.add_child(smelt_text)
	smelt_text.add_child(_small("Smelt iron ore"))
	_smelt_cost = _small("", true)
	smelt_text.add_child(_smelt_cost)
	var minus := _button("-", 28)
	minus.pressed.connect(func() -> void: _smelt_count = maxi(1, _smelt_count - 1))
	smelt_row.add_child(minus)
	_smelt_count_label = _small("1")
	smelt_row.add_child(_smelt_count_label)
	var plus := _button("+", 28)
	plus.pressed.connect(func() -> void: _smelt_count = mini(int(ToolConfig.cfg().smelt_max_count), _smelt_count + 1))
	smelt_row.add_child(plus)
	_smelt_button = _button("Smelt", 64)
	_smelt_button.pressed.connect(_on_smelt_pressed)
	smelt_row.add_child(_smelt_button)
	_bloom_row_shown = not Unlocks.hides_row("forge_bloom")
	_bloom_cost = null
	_bloom_button = null
	_bloom_new = null
	_bloom_seen_t = 0.0
	if _bloom_row_shown:
		_add_bloom_row(column)
	_rows.clear()
	for kind in RECIPE_ORDER:
		if not recipes.has(kind):
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", Ui.px(6))
		column.add_child(row)
		var holder := Control.new()
		holder.custom_minimum_size = Vector2(Ui.px(36), Ui.px(30))
		row.add_child(holder)
		var icon := TextureRect.new()
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_SCALE
		var tex: Texture2D = _icon_of(kind)
		icon.texture = tex
		if tex != null:
			var factor: float = float(maxi(1, floori(minf(holder.custom_minimum_size.x / tex.get_width(), holder.custom_minimum_size.y / tex.get_height()))))
			icon.size = tex.get_size() * factor
			icon.position = ((holder.custom_minimum_size - icon.size) * 0.5).round()
		holder.add_child(icon)
		var text_box := VBoxContainer.new()
		text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text_box.add_theme_constant_override("separation", 0)
		row.add_child(text_box)
		text_box.add_child(_small(_name_of(kind)))
		var cost := _small("", true)
		text_box.add_child(cost)
		var make_button := _button("Make", 64)
		make_button.pressed.connect(_on_make_pressed.bind(kind))
		row.add_child(make_button)
		var queue_button := _button("+ Queue", 80)
		queue_button.pressed.connect(_on_queue_pressed.bind(kind))
		row.add_child(queue_button)
		_rows[kind] = {"cost": cost, "make": make_button}
	column.add_child(_small("Queue (the Smith makes these)"))
	_queue_box = VBoxContainer.new()
	_queue_box.add_theme_constant_override("separation", Ui.px(2))
	column.add_child(_queue_box)
	_toggle_button = _button("", 0)
	_toggle_button.pressed.connect(func() -> void:
		queue_first = not queue_first
		Ui.sfx("ui_click"))
	column.add_child(_toggle_button)
	_status_label = _small("", true)
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_status_label)
	_panel_upkeep(1.0)
	await get_tree().process_frame
	_place_panel()

# The "Forge bloom" row (only after the unlock): an iron bloom, 1 charcoal and a hammer make an ingot; "New" until it has been looked at.
func _add_bloom_row(column: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", Ui.px(6))
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.mouse_entered.connect(func() -> void:
		Unlocks.seen("forge:forge_bloom"))
	column.add_child(row)
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(Ui.px(36), Ui.px(30))
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(holder)
	var icon := TextureRect.new()
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_SCALE
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tex: Texture2D = _icon_of(&"bloom")
	icon.texture = tex
	if tex != null:
		var factor: float = float(maxi(1, floori(minf(holder.custom_minimum_size.x / tex.get_width(), holder.custom_minimum_size.y / tex.get_height()))))
		icon.size = tex.get_size() * factor
		icon.position = ((holder.custom_minimum_size - icon.size) * 0.5).round()
	holder.add_child(icon)
	var text_box := VBoxContainer.new()
	text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_box.add_theme_constant_override("separation", 0)
	text_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(text_box)
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", Ui.px(6))
	title_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text_box.add_child(title_row)
	title_row.add_child(_small("Forge bloom"))
	_bloom_new = _small("New")
	_bloom_new.theme_type_variation = &"BrassLabel"
	_bloom_new.add_theme_color_override("font_color", Color(0.95, 0.78, 0.35))
	_bloom_new.visible = Unlocks.is_new("forge:forge_bloom")
	title_row.add_child(_bloom_new)
	_bloom_cost = _small("", true)
	text_box.add_child(_bloom_cost)
	_bloom_button = _button("Forge", 64)
	_bloom_button.pressed.connect(func() -> void:
		Ui.sfx("ui_click")
		var player: Node2D = get_tree().get_first_node_in_group("player")
		var msg: String = start_bloom_forge(player, player.rest.efficiency() if player != null else 1.0)
		if msg != "" and msg != " ":
			last_message = msg)
	row.add_child(_bloom_button)

func _on_smelt_pressed() -> void:
	var player: Node2D = get_tree().get_first_node_in_group("player")
	var msg: String = start_smelt(player, player.rest.efficiency() if player != null else 1.0, _smelt_count)
	if msg != "" and msg != " ":
		last_message = msg

func _on_make_pressed(kind: StringName) -> void:
	Ui.sfx("ui_click")
	var player: Node = get_tree().get_first_node_in_group("player")
	var msg: String = start_make(kind, player)
	if msg != "":
		_say(msg, player)

func _on_queue_pressed(kind: StringName) -> void:
	Ui.sfx("ui_click")
	queue_add(kind, 1)

func _place_panel() -> void:
	if not is_instance_valid(_panel):
		return
	Ui.wrap_to_window(_panel, _body)
	Ui.fit_scroll(_panel, _scroll, _body)
	_panel.reset_size()
	var size: Vector2 = _panel.get_combined_minimum_size()
	_panel.size = size
	var at: Vector2 = Ui.to_screen(get_viewport(), global_position + Vector2(18, -12))
	var pos: Vector2 = (at + Vector2(float(Ui.px(20)), -size.y * 0.5)).round()
	var screen: Vector2 = Ui.screen_size()
	pos.x = clampf(pos.x, 6.0, maxf(6.0, screen.x - size.x - 6.0))
	pos.y = clampf(pos.y, 6.0, maxf(6.0, screen.y - size.y - 6.0))
	_panel.position = pos

# Every fifth of a second while it is open: the numbers, the buttons' state, the queue (rebuilt only when it changes), the status; closes when he walks away.
func _panel_upkeep(delta: float) -> void:
	var player: Node2D = get_tree().get_first_node_in_group("player")
	if player == null or player.global_position.distance_to(global_position) > close_distance_px:
		close()
		return
	_upkeep += delta
	if _upkeep < 0.2 or not is_instance_valid(_panel):
		return
	_upkeep = 0.0
	_supply_label.text = "Iron ingots %d    Iron ore %d    Fuel %d    Planks %d" % [stock(&"iron_ingot"), stock(&"iron_ore"), fuel_stock(), stock(&"plank")]
	# the "Forge bloom" row appears (or goes) with the unlock: the panel is built again
	if _bloom_row_shown == Unlocks.hides_row("forge_bloom"):
		_build_panel()
		return
	if _bloom_row_shown:
		_supply_label.text += "    Charcoal %d    Blooms %d" % [stock(&"charcoal"), stock(&"bloom")]
		var bloom_short: String = bloom_block()
		var bloom_base: String = "1 iron bloom + %d charcoal + a hammer = %d ingot, %d s" % [charcoal_per_bloom, ingots_per_bloom, int(bloom_forge_time)]
		_bloom_cost.text = bloom_base if bloom_short == "" else "%s - %s" % [bloom_base, bloom_short.to_lower().replace("needs", "missing")]
		_bloom_cost.add_theme_color_override("font_color", Color(0.86, 0.35, 0.3) if bloom_short != "" else Color(0.7, 0.68, 0.6))
		_bloom_button.disabled = bloom_short != "" or is_busy()
		_bloom_button.tooltip_text = bloom_short
		# (looked at: the row has been in view for a few seconds)
		_bloom_seen_t += 0.2
		if _bloom_seen_t >= 3.0:
			Unlocks.seen("forge:forge_bloom")
		_bloom_new.visible = Unlocks.is_new("forge:forge_bloom")
	if _smelt_cost != null:
		var recipe: Dictionary = smelt_recipe()
		var short: String = smelt_block()
		var base: String = "%d iron ore + %d fuel (3 branches or 1 log) = %d ingot, %d s" % [int(recipe["ore"]), int(recipe["fuel"]), int(recipe["ingots"]), int(recipe["time"])]
		_smelt_cost.text = base if short == "" else "%s - %s" % [base, short.to_lower().replace("needs", "missing")]
		_smelt_cost.add_theme_color_override("font_color", Color(0.86, 0.35, 0.3) if short != "" else Color(0.7, 0.68, 0.6))
		_smelt_count_label.text = str(_smelt_count)
		_smelt_button.disabled = short != "" or is_busy()
		_smelt_button.tooltip_text = short
	for kind in _rows:
		var row: Dictionary = _rows[kind]
		var block: String = make_block(kind, player)
		# (the cost, and in red what is missing: "2 iron ingots, 1 plank - missing 1 plank")
		var lack_now: Dictionary = _shortage(recipe_of(kind))
		row["cost"].text = needs_text(recipe_of(kind)) if lack_now.is_empty() else ("%s - missing %s" % [needs_text(recipe_of(kind)), needs_text(lack_now)])
		if block == "The toolbox is full.":
			row["cost"].text = "%s - the toolbox is full" % needs_text(recipe_of(kind))
		elif block == PlankGuard.TEXT:
			row["cost"].text = "%s - %s" % [needs_text(recipe_of(kind)), PlankGuard.TEXT.to_lower()]
		row["cost"].add_theme_color_override("font_color", Color(0.86, 0.35, 0.3) if block != "" else Color(0.7, 0.68, 0.6))
		row["make"].disabled = block != "" or is_busy()
		row["make"].tooltip_text = block
	_toggle_button.text = "Queue first" if queue_first else "Repairs first"
	_status_label.text = (work_text() + (" (%d s)" % int(ceil(float(job["left"]))))) if is_busy() else (last_message if last_message != "" else "Idle")
	var sig: String = str(queue.map(func(e) -> String: return "%s:%d" % [e["kind"], e["count"]]))
	if sig != _queue_sig:
		_queue_sig = sig
		for child in _queue_box.get_children():
			child.queue_free()
		if queue.is_empty():
			_queue_box.add_child(_small("(empty)", true))
		for i in queue.size():
			var line := HBoxContainer.new()
			line.add_theme_constant_override("separation", Ui.px(6))
			var name_label := _small("%s x%d" % [_name_of(queue[i]["kind"]), int(queue[i]["count"])])
			name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			line.add_child(name_label)
			var minus := _button("-", 34)
			minus.pressed.connect(func() -> void:
				queue_remove(i, false))
			line.add_child(minus)
			var gone := _button("x", 34)
			gone.pressed.connect(func() -> void:
				queue_remove(i, true))
			line.add_child(gone)
			_queue_box.add_child(line)
	_place_panel()

