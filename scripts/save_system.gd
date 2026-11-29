class_name SaveSystem
extends Node

# SAVING AND LOADING A RUNNING GAME. One of these stands in every world (GameStart adds it): it autosaves at each new game day and when the player lies down to sleep, and shows the small
# "Game saved" line. The two things it does are static:
#   save(world, slot, name)     reads the world (WorldSaver.capture, on the main thread: a few milliseconds), then rounds and writes it on a thread, so the game does not stop for it
#   load_slot(tree, slot)       reads the files, fades to black, frees the old world, makes the saved one again (the same seed, then the changes) and fades back in
# Saving never changes the game. Loading puts back what outlives a world (static totals, the Unlocks autoload, fast forward, the pause) before the new world is made.

signal saved(slot: String, report: Dictionary)

const TOAST_SECONDS: float = 2.2
const AUTO_NAME: String = "Autosave"

# The thread writing a save (one at a time) and what it is writing.
static var _thread: Thread = null
static var _writing: Dictionary = {}
# The last save: {"ok", "error", "slot", "capture_ms", "write_ms", "bytes"}; the last load: {"ok", "error", "problems", "ms", "restore_ms"}.
static var last_save: Dictionary = {}
static var last_load: Dictionary = {}
static var loading: bool = false
static var saves_made: int = 0

var _was_asleep: bool = false
var _auto_wanted: bool = false
var _toast: Label = null
var _toast_left: float = 0.0
var _ready_frames: int = 0

func _ready() -> void:
	name = "SaveSystem"
	add_to_group("save_system")
	process_mode = Node.PROCESS_MODE_ALWAYS
	var player: Node = get_parent().get_node_or_null("MainCharacter")
	_was_asleep = player != null and player.state == player.State.SLEEPING
	var clock: Node = get_parent().get_node_or_null("GameClock")
	if clock != null:
		clock.day_changed.connect(_on_new_day)

func _exit_tree() -> void:
	if is_instance_valid(_toast):
		_toast.queue_free()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		finish_writing()

func _on_new_day(_day: int) -> void:
	_auto_wanted = true

# Is autosaving switched off (the bug-bash and the older self-checks make hundreds of days: BB_NO_AUTOSAVE=1)?
static func autosave_off() -> bool:
	return OS.get_environment("BB_NO_AUTOSAVE") == "1"

func _process(delta: float) -> void:
	_poll()
	# (not in the first frames: a world that has just been made, or loaded, is not a new day)
	if _ready_frames < 5:
		_ready_frames += 1
		var p0: Node = get_parent().get_node_or_null("MainCharacter")
		_was_asleep = p0 != null and p0.state == p0.State.SLEEPING
		return
	var player: Node = get_parent().get_node_or_null("MainCharacter")
	var asleep: bool = player != null and player.state == player.State.SLEEPING
	if asleep and not _was_asleep:
		_auto_wanted = true
	_was_asleep = asleep
	if _auto_wanted and not autosave_off() and not loading and _thread == null and can_save(get_parent()) == "":
		_auto_wanted = false
		var r: Dictionary = save(get_parent(), SaveFiles.AUTO_SLOT, AUTO_NAME)
		if not bool(r["ok"]):
			say("The game could not be saved: %s" % r["error"])
	if _toast_left > 0.0:
		_toast_left -= delta / maxf(0.01, Engine.time_scale)
		if is_instance_valid(_toast):
			_toast.modulate.a = clampf(_toast_left / 0.6, 0.0, 1.0)
			_place_toast()
			if _toast_left <= 0.0:
				_toast.visible = false

# A small line in the bottom right corner: it takes no click and stops nothing.
func say(text: String) -> void:
	if not is_instance_valid(_toast):
		_toast = Ui.screen_label("small")
		_toast.name = "SaveToast"
		_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_toast.process_mode = Node.PROCESS_MODE_ALWAYS
	_toast.text = text
	_toast.visible = true
	_toast.modulate.a = 1.0
	_toast_left = TOAST_SECONDS
	_place_toast()

func _place_toast() -> void:
	var size: Vector2 = _toast.get_combined_minimum_size()
	_toast.size = size
	var margin: float = float(Ui.px(10))
	_toast.position = Ui.snap(Ui.screen_size() - size - Vector2(margin, margin))

func toast_rect() -> Rect2:
	return _toast.get_global_rect() if is_instance_valid(_toast) and _toast.visible else Rect2()

# --- Saving ----------------------------------------------------------------------------------------------------------------

static func current_world(tree: SceneTree) -> Node:
	for w in tree.get_nodes_in_group("world_root"):
		if not w.is_queued_for_deletion():
			return w
	return null

# "" when this world can be saved now, else why not.
static func can_save(world: Node) -> String:
	if world == null or world.is_queued_for_deletion():
		return "There is no game to save."
	var player: Node = world.get_node_or_null("MainCharacter")
	if player != null and player.dead:
		return "The game is over: there is nothing to save."
	var voyage: Node = world.get_node_or_null("Voyage")
	if voyage != null and voyage.is_landing:
		return "You are stepping ashore: save again in a moment."
	if player != null and player.transitioning and voyage == null:
		return "Wait until you are through the door."
	return ""

static func header_for(world: Node, state: Dictionary, name_text: String) -> Dictionary:
	var clock: Node = world.get_node_or_null("GameClock")
	var voyage: Node = world.get_node_or_null("Voyage")
	var living: int = 0
	for c in state["colonists"]:
		if c["state"] != "dead":
			living += 1
	var place: String = "At sea, choosing where to land" if world.intro_preview else ("Ashore" if voyage == null or voyage.mode == Voyage.Mode.ASHORE else "Afloat off the settlement")
	var stamp: Dictionary = Time.get_datetime_dict_from_system()
	return {"name": name_text, "saved_at": Time.get_unix_time_from_system(), "saved_text": "%04d-%02d-%02d %02d:%02d" % [stamp["year"], stamp["month"], stamp["day"], stamp["hour"], stamp["minute"]],
		"day": clock.day if clock != null else 0, "time": clock.clock_text() if clock != null else "", "colonists": living, "place": place}

static func _thumbnail(world: Node) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var texture: Texture2D = world.get_viewport().get_texture()
	if texture == null:
		return null
	var image: Image = texture.get_image()
	if image == null or image.is_empty():
		return null
	image.resize(SaveFiles.THUMB_SIZE.x, SaveFiles.THUMB_SIZE.y, Image.INTERPOLATE_NEAREST)
	return image

# Saves `world` into `slot`. With `wait` the files are written before it returns. {"ok", "error", "capture_ms", ...}
static func save(world: Node, slot: String, name_text: String, wait: bool = false) -> Dictionary:
	var why: String = can_save(world)
	if why != "":
		return {"ok": false, "error": why}
	finish_writing()
	var t0: int = Time.get_ticks_usec()
	var state: Dictionary = WorldSaver.capture(world, false)
	var header: Dictionary = header_for(world, state, name_text)
	var image: Image = _thumbnail(world)
	var capture_ms: float = float(Time.get_ticks_usec() - t0) / 1000.0
	_writing = {"slot": slot, "capture_ms": capture_ms, "system": world.get_node_or_null("SaveSystem")}
	saves_made += 1
	_thread = Thread.new()
	_thread.start(SaveFiles.write_captured.bind(slot, state, header, image))
	if wait:
		finish_writing()
		return last_save
	return {"ok": true, "error": "", "capture_ms": capture_ms}

# Waits for the save being written, if any.
static func finish_writing() -> void:
	if _thread == null:
		return
	var report: Dictionary = _thread.wait_to_finish()
	_thread = null
	last_save = {"ok": report["ok"], "error": report["error"], "slot": _writing["slot"], "capture_ms": _writing["capture_ms"], "write_ms": report["ms"], "bytes": report["bytes"]}
	var system = _writing.get("system")
	_writing = {}
	if system != null and is_instance_valid(system) and system.is_inside_tree():
		system.say("Game saved" if bool(report["ok"]) else "The game could not be saved: %s" % report["error"])
		system.saved.emit(last_save["slot"], last_save)

static func _poll() -> void:
	if _thread != null and not _thread.is_alive():
		finish_writing()

static func writing() -> bool:
	return _thread != null

# --- Loading ---------------------------------------------------------------------------------------------------------------

# Loads a slot over whatever is running. Returns "" once the loading has begun, else the message to show.
static func load_slot(tree: SceneTree, slot: String, from_backup: bool = false) -> String:
	if loading:
		return "A game is already being loaded."
	finish_writing()
	var r: Dictionary = SaveFiles.read(slot, from_backup)
	if not bool(r["ok"]):
		last_load = {"ok": false, "error": r["error"], "problems": []}
		return r["error"]
	var loader := Loader.new()
	loader.name = "SaveLoader"
	loader.state = r["state"]
	tree.root.add_child(loader)
	return ""

# What a loading needs while it runs: the fade, and a node that lives through the change of worlds.
class Loader extends Node:
	var state: Dictionary = {}

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		_run()

	func _run() -> void:
		SaveSystem.loading = true
		var fade: Node = load("res://scripts/screen_fade.gd").new()
		fade.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(fade)
		await fade.fade_out(0.3)
		var old: Node = SaveSystem.current_world(get_tree())
		var host: Node = old.get_parent() if old != null else get_tree().root
		await SaveSystem.replace_world(get_tree(), old, host, state)
		await fade.fade_in(0.4)
		SaveSystem.loading = false
		queue_free()

# The world `old` (may be null) goes and the saved one is made under `host`, at once (no fade). Returns last_load. With `keep_still` the world is left paused (the self-check compares it first).
static func replace_world(tree: SceneTree, old: Node, host: Node, state: Dictionary, keep_still: bool = false) -> Dictionary:
	var was_loading: bool = loading
	loading = true
	var t0: int = Time.get_ticks_usec()
	_close_everything(tree, old)
	# (nothing of the world moves while it is taken down and put together)
	Ui.hold_pause = true
	Ui.update_pause()
	var shell: Node = Ui.shell if Ui.shell != null and (old == null or Ui.shell.world == old) else null
	var scene: PackedScene = shell.world_scene if shell != null else load("res://scenes/lumberjack_test.tscn")
	if old != null and is_instance_valid(old):
		if shell != null:
			shell.world = null
		old.queue_free()
		await tree.process_frame
		await tree.process_frame
	WorldSaver.reset_globals()
	var info: Dictionary = state["world"]
	var world: Node = scene.instantiate()
	world.restoring = true
	world.opening_mode = bool(info["opening_mode"])
	world.island_seed = int(info["seed"])
	world.intro_preview = bool(info["preview"])
	world.landing_site = SaveFiles.untag(info["landing_site"])
	world.vessel_state = SaveFiles.untag(info["vessel_state"])
	var points: Array = SaveFiles.untag(info["tree_points"])
	world.tree_points_override = points
	var scatter: Dictionary = info.get("scatter", {})
	world.trees_count_multiplier = float(scatter.get("trees", world.trees_count_multiplier))
	for pair in [["BerryField", "bush_count", "bushes"], ["GrassField", "patch_count", "grass"]]:
		var field: Node = world.get_node_or_null(pair[0])
		if field != null and scatter.has(pair[2]):
			field.set(pair[1], int(scatter[pair[2]]))
	if shell != null:
		shell.set_world(world)
	else:
		host.add_child(world)
		if world.intro_preview:
			world.add_child(Voyage.new())
	var r: Dictionary = await WorldSaver.restore(world, state)
	var restore_ms: float = float(Time.get_ticks_usec() - t0) / 1000.0
	Ui.hold_pause = keep_still
	Ui.update_pause()
	WorldSaver.open_letter(world, state.get("ui", {}))
	var camera: Node = world.get_node_or_null("Camera2D")
	if camera != null:
		camera.snap()
	last_load = {"ok": r["ok"], "error": "" if bool(r["ok"]) else "Loaded with problems: %s" % "; ".join(r["problems"]), "problems": r["problems"], "index": r["index"], "grid": r["grid"],
		"restore_ms": restore_ms, "ms": float(Time.get_ticks_usec() - t0) / 1000.0, "world": world}
	for problem in r["problems"]:
		push_warning("Load: %s" % problem)
	loading = was_loading
	return last_load

# Panels, the pause, a sleep in progress and the fast forward of the world that is going.
static func _close_everything(tree: SceneTree, old: Node) -> void:
	if Ui.pause_menu != null:
		Ui.pause_menu.resume()
	for i in 12:
		if not Ui.close_top_panel():
			break
	Ui.reading_letter = false
	Ui.game_over = null
	if old != null and is_instance_valid(old):
		var player: Node = old.get_node_or_null("MainCharacter")
		if player != null and player._sleep_skip != null:
			player._sleep_skip.abort_now()
	var fast: Node = tree.root.get_node_or_null("FastForward")
	if fast != null:
		fast.locked = false
		fast.set_index(0)
	AudioManager.set_quiet(0.0)
	Ui.update_pause()
