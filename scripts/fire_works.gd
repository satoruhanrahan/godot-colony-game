class_name FireWorks
extends Node2D

# THE BASE OF THE TIER-2 IRON CHAIN'S BUILDINGS (charcoal_burn.gd, bloomery.gd): a building you LOAD by hand (one item per E press), LIGHT with the fire starter (E held: spark presses, as at
# the campfire), leave to run UNATTENDED for a set time of game time, and then COLLECT from (E with empty hands takes one finished item at a time). The timers read the game clock's
# clock_delta (like the campfire), so a run goes on while he sleeps and finishes through the sleep skip.
#
# HIDDEN UNTIL THE MINING STAR IS RETURNED HOME (unlocks.gd, "star_mining"): nothing here can be built or seen before; a building that already stands when the star is locked again (debug)
# stays in the world but cannot be started (loading, lighting, relining say "It will not start."); what is running finishes and what is waiting can still be collected, and its hover
# shows only what is needed to avoid breaking (a time left, the number waiting), never anything about the unlock.
#
# One user at a time (claimed_by, only for the spark presses). Hover: readout() (the hover_names system asks it). Saved and loaded: save_state / load_state (Colony.workshop_state).
# A subclass says what it takes and gives: accepts / load_one / ready_block / begin_run / finish_run / readout_text / hold_text / holds_of, and its pictures (art_unlit / art_lit).

signal finished(works: Node2D)

const STAR: String = "star_mining"
const FoodConfig = preload("res://scripts/food_config.gd")
const Items = preload("res://scripts/items.gd")
const WorkFx = preload("res://scripts/work_fx.gd")
const Logistics = preload("res://scripts/logistics.gd")
const NOT_STARTABLE: String = "It will not start."

@export var building_type: BuildingType
# How many 32 px cells wide and deep it stands (its collision and hover use this; the picture is drawn at its own size, never scaled).
@export var cells: Vector2i = Vector2i(1, 1)

var lit: bool = false
# The clock-seconds the running work (a burn, a smelt, a relining) still has to go; 0 when nothing runs.
var run_left: float = 0.0
var run_total: float = 0.0
# Finished things waiting to be collected (of output_kind).
var output: int = 0
var output_kind: StringName = &""
var claimed_by = null
var spark_count: int = 0
var last_message: String = ""
# How many runs this building has finished (the bug-bash and the self-check read it).
var runs_done: int = 0

var sprite: Sprite2D
var glow: Sprite2D
var _claim_left: float = 0.0
var _t: float = 0.0
var _loop: int = 0
var _clock: Node = null
var _frames_cache: Dictionary = {}
var _frame_art: Dictionary = {}

# --- What a subclass says ---------------------------------------------------------------------------------------------------------------------------

func works_kind() -> String:
	return "works"

func display_title() -> String:
	return "Works"

# Does it take this item kind now (the loading)?  "" = yes, else the reason it does not.
func load_block(_kind: StringName) -> String:
	return "Nothing to load."

# One item of this kind goes in (the player's hands/log have already been checked); returns "" or a message.
func load_one(_kind: StringName) -> String:
	return ""

# "" when it can be lit now, else why not ("Needs ...").
func ready_block() -> String:
	return "Nothing to burn."

# The light has caught: start the run (sets run_left / run_total).
func begin_run() -> void:
	pass

# The run is over (run_left reached 0): turn what was loaded into what it makes.
func finish_run() -> void:
	pass

# The state as a line for the hover ("loaded 6/9", "burning, 62 s left", ...), when the star is unlocked.
func state_text() -> String:
	return ""

# How many of this item kind it is holding (loaded or waiting): for the ledger.
func holds_of(_kind: StringName) -> int:
	return 0

func save_extra() -> Dictionary:
	return {}

func load_extra(_d: Dictionary) -> void:
	pass

# The picture: the frames of the unlit / lit state (each a Texture2D, one frame for a still picture), their durations (seconds), and whether it is a placeholder (drawn / darkened).
func art_frames(_is_lit: bool) -> Dictionary:
	return {"frames": [], "durations": [0.15], "placeholder": true}

# --- Set up -----------------------------------------------------------------------------------------------------------------------------------------

func _ready() -> void:
	add_to_group("fire_works")
	add_to_group("build_blockers")
	sprite = Sprite2D.new()
	sprite.name = "Sprite"
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(sprite)
	glow = Sprite2D.new()
	glow.name = "Glow"
	glow.z_index = 10
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1, 1, 1, 1))
	gradient.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = gradient
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 80
	tex.height = 80
	glow.texture = tex
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	glow.material = mat
	glow.visible = false
	add_child(glow)
	var body := StaticBody2D.new()
	body.name = "Collision"
	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(float(cells.x) * 32.0 - 4.0, 8.0)
	shape.shape = rect
	shape.position = Vector2(0, -4)
	body.add_child(shape)
	add_child(body)
	_update_look()
	SpatialIndex.track(self)

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

func _exit_tree() -> void:
	_stop_loop()

func _game_clock() -> Node:
	if _clock == null:
		_clock = get_tree().get_first_node_in_group("game_clock")
	return _clock

func available() -> bool:
	return Unlocks.is_unlocked(STAR)

# --- Geometry ---------------------------------------------------------------------------------------------------------------------------------------

func footprint_rect() -> Rect2:
	return Rect2(global_position + Vector2(-float(cells.x) * 16.0, -float(cells.y) * 32.0), Vector2(float(cells.x) * 32.0, float(cells.y) * 32.0))

func hover_rect() -> Rect2:
	return footprint_rect()

# Where someone stands to use it: just in front.
func interact_point() -> Vector2:
	return global_position + Vector2(0, -4)

func use_spot() -> Vector2:
	return global_position + Vector2(0, 9)

func hammer_spot_world() -> Vector2:
	return Logistics.beside_spot(global_position, Vector2(-22, 0))

# --- Time -------------------------------------------------------------------------------------------------------------------------------------------

func is_running() -> bool:
	return run_left > 0.0

func _process(delta: float) -> void:
	_t += delta
	var clock: Node = _game_clock()
	if run_left > 0.0 and clock != null:
		advance(clock.clock_delta)
	if claimed_by != null:
		if not is_instance_valid(claimed_by):
			claimed_by = null
			spark_count = 0
		else:
			_claim_left -= delta
			if _claim_left <= 0.0:
				claimed_by = null
				spark_count = 0
	_update_look()

# `seconds` of game time pass (the sleep skip calls _process with a big clock_delta; the self-check calls this directly).
func advance(seconds: float) -> void:
	if run_left <= 0.0:
		return
	run_left -= seconds
	if run_left <= 0.0:
		run_left = 0.0
		var was_lit: bool = lit
		lit = false
		_stop_loop()
		if was_lit or run_total > 0.0:
			finish_run()
			runs_done += 1
			run_total = 0.0
			finished.emit(self)
			AudioManager.play("bake_done", global_position)
			load("res://scripts/work_feedback.gd").completed(get_tree(), global_position + Vector2(0, -14))

# --- Claims (the spark presses) -------------------------------------------------------------------------------------------------------------------------

func try_claim(who) -> bool:
	if claimed_by != null and claimed_by != who and is_instance_valid(claimed_by):
		return false
	claimed_by = who
	_claim_left = FoodConfig.cfg().press_claim_seconds
	return true

func release_claim(who) -> void:
	if claimed_by == who:
		claimed_by = null
		spark_count = 0

# --- What he does here ------------------------------------------------------------------------------------------------------------------------------

# The actions he could do with what he holds: [] or kinds of "fw_load" / "fw_reline" / "fw_light" / "fw_take" (the interaction offers them).
func actions_for(player) -> Array[String]:
	var out: Array[String] = []
	if player == null:
		return out
	var held: StringName = player.held_tool
	if player.dragger.is_dragging():
		if player.dragging_log() and load_block(&"log") == "" and available():
			out.append("fw_load")
		return out
	if held == &"fire_starter":
		if available() and not lit and run_left <= 0.0 and ready_block() == "":
			out.append("fw_light")
		return out
	if held != &"" and Items.is_item(held):
		if available() and load_block(held) == "":
			out.append(reload_verb(held))
		return out
	if held == &"" and output > 0 and not player.hands_occupied():
		out.append("fw_take")
	return out

# "fw_load" for loading, a subclass can say "fw_reline" for the clay of a relining.
func reload_verb(_kind: StringName) -> String:
	return "fw_load"

func press(player, verb: String) -> String:
	match verb:
		"fw_load", "fw_reline":
			return press_load(player)
		"fw_light":
			return press_light(player)
		"fw_take":
			return take_output(player)
	return ""

# Takes what he holds (a log he drags, a branch, an item) into it, one at a time.
func press_load(player) -> String:
	if not available():
		return NOT_STARTABLE
	var kind: StringName = player.held_tool
	var is_log: bool = false
	if player.dragger.is_dragging():
		if not player.dragging_log():
			return "A %s does not go in there." % HeavyItem.name_of(player.dragger.heavy_kind()).to_lower()
		kind = &"log"
		is_log = true
	var block: String = load_block(kind)
	if block != "":
		return block
	var msg: String = load_one(kind)
	if msg != "":
		return msg
	if is_log:
		player.dragger.release()
		if player.drag_tree != null:
			player.drag_tree.finish_log()
		player.drag_tree = null
	else:
		player.hands.clear()
	AudioManager.play("drop", global_position)
	return ""

# One press of the fire starter.
func press_light(player) -> String:
	if not available():
		return NOT_STARTABLE
	if player.held_tool != &"fire_starter":
		return ""
	if lit or run_left > 0.0:
		return "Already burning."
	var block: String = ready_block()
	if block != "":
		return block
	if not try_claim(player):
		return "Someone is using it."
	AudioManager.play("spark", global_position)
	WorkFx.spark(get_tree(), global_position + Vector2(0, -6))
	player._play_action(&"spark", global_position)
	spark_count += 1
	if spark_count >= FoodConfig.cfg().spark_presses:
		spark_count = 0
		claimed_by = null
		lit = true
		begin_run()
		AudioManager.play("fire_light", global_position)
		_loop = AudioManager.play_loop("fire_loop", global_position, 1.0, -8.0)
	return ""

# E with empty hands: one finished item into the hands.
func take_output(player) -> String:
	if output <= 0:
		return ""
	if player.hands_occupied() or player.dragger.is_dragging():
		return "Hands full"
	player.hands.pick_up(output_kind, 1, false)
	output -= 1
	AudioManager.play("pickup", global_position)
	return ""

func _stop_loop() -> void:
	if _loop != 0:
		AudioManager.stop_loop(_loop)
		_loop = 0

# --- Looks ------------------------------------------------------------------------------------------------------------------------------------------

func _frames_for(is_lit: bool) -> Dictionary:
	var key: String = "lit" if is_lit else "unlit"
	if not _frames_cache.has(key):
		_frames_cache[key] = art_frames(is_lit)
	return _frames_cache[key]

func _update_look() -> void:
	if sprite == null:
		return
	var art: Dictionary = _frames_for(lit)
	var frames: Array = art["frames"]
	if frames.is_empty():
		return
	var index: int = 0
	if lit and frames.size() > 1:
		var durations: Array = art["durations"]
		var total: float = 0.0
		for d in durations:
			total += float(d)
		var at: float = fmod(_t, maxf(0.1, total))
		for i in durations.size():
			if at < float(durations[i]):
				index = i
				break
			at -= float(durations[i])
	var tex: Texture2D = frames[mini(index, frames.size() - 1)]
	if sprite.texture != tex:
		sprite.texture = tex
		sprite.offset = foot_offset(tex)
	sprite.modulate = art.get("modulate", Color(1, 1, 1))
	if lit:
		var clock: Node = _game_clock()
		var dark: float = clock.darkness() if clock != null else 0.0
		glow.position = Vector2(0, -float(cells.y) * 14.0)
		glow.visible = dark > 0.05
		glow.modulate = Color(1.0, 0.6, 0.26, 0.55 * dark * (0.9 + 0.1 * sin(_t * 9.0)))
	else:
		glow.visible = false

# The sprite offset that puts the bottom of what is drawn at the origin and its middle on it (the picture is drawn at its own size).
static func foot_offset(tex: Texture2D) -> Vector2:
	var img: Image = tex.get_image()
	var used: Rect2i = img.get_used_rect()
	if used.size.x <= 0 or used.size.y <= 0:
		return Vector2(0, -tex.get_height() * 0.5)
	return Vector2(tex.get_width() * 0.5 - (used.position.x + used.size.x * 0.5), tex.get_height() * 0.5 - used.end.y)

# A horizontal strip of `frame` px wide pictures as frames (one frame for a single picture).
static func strip_frames(path: String, frame_w: int, frame_h: int) -> Array[Texture2D]:
	var out: Array[Texture2D] = []
	var sheet: Texture2D = load(path)
	if sheet == null:
		return out
	for i in maxi(1, int(sheet.get_width() / frame_w)):
		var atlas := AtlasTexture.new()
		atlas.atlas = sheet
		atlas.region = Rect2(i * frame_w, 0, frame_w, frame_h)
		out.append(atlas)
	return out

# Frame times from the picture's .json (Aseprite), else `fallback` seconds a frame.
static func json_durations(png_path: String, count: int, fallback: float = 0.12) -> Array[float]:
	var out: Array[float] = []
	var json_path: String = png_path.get_basename() + ".json"
	if FileAccess.file_exists(json_path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(json_path))
		if parsed is Dictionary and parsed.has("frames"):
			for key in parsed["frames"]:
				out.append(float(parsed["frames"][key].get("duration", 100)) / 1000.0)
	while out.size() < count:
		out.append(fallback)
	return out

# --- The hover --------------------------------------------------------------------------------------------------------------------------------------

func _time_left_text() -> String:
	return "%d s left" % int(ceil(run_left))

# While the star is locked again (debug): only what is needed so nothing breaks - the name, a run that is going, what is waiting.
func bare_text() -> String:
	var text: String = display_title()
	if run_left > 0.0:
		text += " (%s)" % _time_left_text()
	elif output > 0:
		text += " (%d ready)" % output
	return text

func readout() -> String:
	if not available():
		return bare_text()
	var s: String = state_text()
	return "%s: %s" % [display_title(), s] if s != "" else display_title()

# --- Saving -----------------------------------------------------------------------------------------------------------------------------------------

func save_state() -> Dictionary:
	var d: Dictionary = {"lit": lit, "run_left": run_left, "run_total": run_total, "output": output, "output_kind": String(output_kind), "runs_done": runs_done}
	d.merge(save_extra())
	return d

func load_state(d: Dictionary) -> void:
	lit = bool(d.get("lit", false))
	run_left = float(d.get("run_left", 0.0))
	run_total = float(d.get("run_total", 0.0))
	output = int(d.get("output", 0))
	output_kind = StringName(d.get("output_kind", ""))
	runs_done = int(d.get("runs_done", 0))
	claimed_by = null
	spark_count = 0
	load_extra(d)
	_stop_loop()
	if lit and run_left > 0.0:
		_loop = AudioManager.play_loop("fire_loop", global_position, 1.0, -8.0)
	if sprite != null:
		_update_look()
