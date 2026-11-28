class_name Boulder
extends Node2D

# A BOULDER on the island (placed from the island seed by IslandGen.build_island, 3 to 6 of them, on land away from the house and the beach). It blocks movement like a tree and has
# `charges` (3). QUARRYING: with the PICKAXE in his hands the player holds E at it (the hold repeats the press; letting go starts the charge over); without one it says "Needs a
# pickaxe". One charge takes quarry_time (10 s; a tired or hungry player takes longer), one action tick of wear for the PICKAXE every strike_seconds (1 s) of it (tool_wear.gd: the
# pickaxe's, never the hammer's), the mining animation (the shared "quarry" work, sprites/main_character_mining.png) and sparks. A finished charge gives 1 LARGE STONE and 2 FLAT
# STONES beside the boulder. After the third charge the boulder turns into RUBBLE: a flat, non-blocking decoration (rubble.gd) lying where it stood. Hover: "Boulder (3 left)".
# One user at a time. A colonist quarries it with the QuarryJob (work_jobs.gd): the same charge, counted in his swings, then complete_charge().

signal quarried(boulder: Node2D, charges_left: int)

const WorkFx = preload("res://scripts/work_fx.gd")
const Items = preload("res://scripts/items.gd")

# What the hover line and the press say without a pickaxe in the hands.
const NEEDS_PICKAXE: String = "Needs a pickaxe"

@export var charges: int = 3
@export var quarry_time: float = 10.0
@export var strike_seconds: float = 1.0
@export var large_stones_per_charge: int = 1
@export var flat_stones_per_charge: int = 2
# A held E keeps the charge going this long after each press.
@export var press_grace_seconds: float = 0.8

var claimed_by = null
# The swings a colonist has made on the current charge (kept here, so a pickaxe that has to be mended or a job that is interrupted loses nothing).
var colonist_swings: int = 0
# {"who", "left", "strike_left", "speed", "grace"}; empty when nobody is quarrying.
# (it only needs a frame while somebody is at work on it)
var job: Dictionary = {}:
	set(value):
		job = value
		set_process(not job.is_empty())
# Seconds still to quarry of a charge the player stopped half way (-1: none): the progress is kept, never lost silently.
var kept_left: float = -1.0
var charges_total: int = 3

@onready var sprite: Sprite2D = $Sprite

func _ready() -> void:
	add_to_group("boulders")
	add_to_group("build_blockers")
	charges_total = charges
	sprite.texture = StoneArt.texture(&"boulder")
	StoneArt.place(sprite)
	SpatialIndex.track(self)
	set_process(not job.is_empty())

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

func interact_point() -> Vector2:
	return global_position + Vector2(0, 5)

func footprint_rect() -> Rect2:
	return Rect2(global_position + Vector2(-14, -24), Vector2(28, 26))

func readout() -> String:
	return "Boulder (%d left)" % charges

func is_busy() -> bool:
	return not job.is_empty()

func progress() -> float:
	if job.is_empty():
		return 0.0
	return clampf(1.0 - float(job["left"]) / maxf(0.01, quarry_time), 0.0, 1.0)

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

# One press of E (held, so it comes again and again) with the pickaxe in the hands. "" or the reason it cannot be done.
func press_quarry(who) -> String:
	if charges <= 0:
		return ""
	if who.held_tool != &"pickaxe":
		return NEEDS_PICKAXE
	var block: String = who.worn_out_block(&"pickaxe")
	if block != "":
		return block
	if claimed_by != null and is_instance_valid(claimed_by) and claimed_by != who:
		return "Someone is quarrying it."
	claimed_by = who
	if job.is_empty():
		# (a charge he stopped half way resumes from what was done: kept_left)
		job = {"who": who, "left": kept_left if kept_left > 0.0 else quarry_time, "strike_left": strike_seconds, "speed": 1.0, "grace": press_grace_seconds}
		kept_left = -1.0
	job["grace"] = press_grace_seconds
	job["speed"] = maxf(0.1, who.rest.efficiency())
	who._note_work(&"quarry", self)
	who._play_action(&"quarry", global_position)
	return ""

func _process(delta: float) -> void:
	if job.is_empty():
		return
	var who = job.get("who")
	if who == null or not is_instance_valid(who) or who.held_tool != &"pickaxe":
		_stop()
		return
	job["grace"] = float(job["grace"]) - delta
	if float(job["grace"]) <= 0.0:
		# (the presses stopped: the charge keeps what was done)
		_stop()
		return
	var step: float = delta * float(job["speed"])
	job["left"] = float(job["left"]) - step
	job["strike_left"] = float(job["strike_left"]) - step
	if float(job["strike_left"]) <= 0.0:
		job["strike_left"] = float(job["strike_left"]) + strike_seconds
		# a spark and the sound of the blow (the pickaxe wears per finished charge, see _finish_charge)
		strike_effects()
	if float(job["left"]) <= 0.0:
		_finish_charge()

# The spark and the sound of one blow of the pickaxe.
func strike_effects() -> void:
	WorkFx.spark(get_tree(), global_position + Vector2(0, -10))
	AudioManager.play("hammer_hit", global_position, 0.8, -4.0)

func _stop(keep: bool = true) -> void:
	var who = job.get("who")
	if keep and not job.is_empty() and float(job["left"]) < quarry_time - 0.05:
		kept_left = float(job["left"])
	job = {}
	if claimed_by == who:
		claimed_by = null

# One tick per strike_seconds of the charge (quarry_time / strike_seconds ticks: 10 with the defaults).
func strikes_per_charge() -> int:
	return maxi(1, roundi(quarry_time / maxf(0.1, strike_seconds)))

func _finish_charge() -> void:
	# (a charge in hand is always finished: the pickaxe wears per finished charge, quarry_wear units, and is only refused for the NEXT one)
	var who = job.get("who")
	if who != null and is_instance_valid(who):
		who.wear_held(&"quarry", ToolWear.quarry_wear())
	_stop(false)
	kept_left = -1.0
	complete_charge()

# The charge is done (for the player: _finish_charge; for a colonist: his QuarryJob after its swings, which wore his pickaxe one tick each): 1 large stone and 2 flat stones lie
# beside the boulder, the boulder has one charge less and after the last it is rubble. Returns the large stone (claimed for `by` when given, so nobody else takes it meanwhile).
func complete_charge(by = null) -> Node2D:
	charges -= 1
	kept_left = -1.0
	var parent: Node = get_parent()
	var made: Node2D = null
	for i in large_stones_per_charge:
		var stone: Node2D = LargeStone.spawn(parent, _spot_beside(i))
		if by != null:
			stone.set_meta(&"claimed_by", by)
		if made == null:
			made = stone
	for i in flat_stones_per_charge:
		Items.spawn(&"flat_stone", parent, _spot_beside(large_stones_per_charge + i))
	AudioManager.play("stone_place", global_position)
	load("res://scripts/work_feedback.gd").completed(get_tree(), global_position + Vector2(0, -8))
	quarried.emit(self, charges)
	if charges <= 0:
		_become_rubble()
	return made

# Free ground round the boulder (the first one in front of it).
func _spot_beside(index: int) -> Vector2:
	var offsets: Array[Vector2] = [Vector2(-18, 12), Vector2(0, 16), Vector2(18, 12), Vector2(-24, 2), Vector2(24, 2)]
	var want: Vector2 = global_position + offsets[index % offsets.size()]
	var GP = load("res://scripts/ground_placement.gd")
	var spot: Vector2 = GP.find_free_ground_near(get_tree(), want, Vector2(14, 10), GP.MAP, 64.0)
	return want if spot == Vector2.INF else spot

# The boulder is gone: a flat piece of rubble lies there, nothing blocks any more.
func _become_rubble() -> void:
	# (a boulder with no charge left is dealt with: its Quarry marks go with it, here and now: designation_mode.gd)
	load("res://scripts/designation_mode.gd").clear_for(get_tree(), self)
	var rubble := Rubble.new()
	rubble.name = "Rubble"
	rubble.position = position
	remove_from_group("boulders")
	remove_from_group("build_blockers")
	get_parent().add_child(rubble)
	queue_free()
