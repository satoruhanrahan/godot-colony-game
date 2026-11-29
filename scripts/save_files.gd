class_name SaveFiles
extends RefCounted

# THE SAVES ON DISK. One folder per save in user://saves/<slot>/ (slots "slot1", "slot2", "slot3" and "auto"):
#   header.json   small and readable: save_version, game version, name, real time, game day and time, colonist count, where the game stands, the state file's size and checksum
#   state.json    the whole state (world_saver.gd), JSON with tabs: readable, and small (the world is saved as its seed plus what changed)
#   thumb.png     a small picture of the view (only when there is something to draw it with)
# WRITING IS ATOMIC: everything goes into <slot>.new, the files are read back and checked, then the old save becomes <slot>.bak (one backup is kept) and the new folder is renamed to <slot>. A
# crash at any moment leaves a whole save in <slot> or <slot>.bak. READING never trusts a file: a missing, cut or edited one, or one from a newer version of the game, gives a message.
# A change of format raises SAVE_VERSION and adds a migrate_vN_to_vN+1 function to _migrate().

const SAVE_VERSION: int = 1
const GAME_VERSION: String = "0.3"
const MANUAL_SLOTS: Array[String] = ["slot1", "slot2", "slot3"]
const AUTO_SLOT: String = "auto"
const SLOT_TITLES: Dictionary = {"slot1": "Slot 1", "slot2": "Slot 2", "slot3": "Slot 3", "auto": "Autosave"}
const THUMB_SIZE: Vector2i = Vector2i(160, 90)

# Where the saves are (tests point it somewhere else; BB_SAVE_DIR does the same for a whole run).
static var root: String = ""

static func dir() -> String:
	if root == "":
		var env: String = OS.get_environment("BB_SAVE_DIR")
		root = env if env != "" else "user://saves"
	return root

static func slot_dir(slot: String) -> String:
	return "%s/%s" % [dir(), slot]

static func slots() -> Array[String]:
	var out: Array[String] = MANUAL_SLOTS.duplicate()
	out.append(AUTO_SLOT)
	return out

# --- The text -------------------------------------------------------------------------------------------------------------

# A value ready for JSON: vectors and rectangles as lists, names as strings, numbers to eight decimals and a whole one as a whole number (so that the same state always gives the same text: read back,
# a number can differ in its last digit, which the rounding takes away; a position, held in 32 bits, comes back exactly).
static func plain(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			if not is_finite(v):
				return 0
			var f: float = v if absf(v) >= 1.0e7 else roundf(v * 1.0e8) / 1.0e8
			if f == floorf(f) and absf(f) < 9.0e15:
				return int(f)
			return f
		TYPE_VECTOR2:
			return [plain(v.x), plain(v.y)]
		TYPE_VECTOR2I:
			return [v.x, v.y]
		TYPE_RECT2:
			return [plain(v.position.x), plain(v.position.y), plain(v.size.x), plain(v.size.y)]
		TYPE_STRING_NAME:
			return String(v)
		TYPE_COLOR:
			return v.to_html(true)
		TYPE_DICTIONARY:
			var d: Dictionary = {}
			for k in v:
				var key: String = "%d,%d" % [k.x, k.y] if typeof(k) == TYPE_VECTOR2I else str(k)
				d[key] = plain(v[k])
			return d
		TYPE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_BYTE_ARRAY:
			var a: Array = []
			for item in v:
				a.append(plain(item))
			return a
		TYPE_OBJECT:
			push_error("SaveFiles: an object was left in the state")
			return null
	return v

static func vec(v: Variant) -> Vector2:
	if v is Vector2:
		return v
	return Vector2(float(v[0]), float(v[1])) if v is Array and v.size() >= 2 else Vector2.ZERO

static func veci(v: Variant) -> Vector2i:
	if v is Vector2i:
		return v
	return Vector2i(int(v[0]), int(v[1])) if v is Array and v.size() >= 2 else Vector2i.ZERO

static func rect(v: Variant) -> Rect2:
	return Rect2(float(v[0]), float(v[1]), float(v[2]), float(v[3])) if v is Array and v.size() >= 4 else Rect2()

# JSON reads every number as a float: the whole ones become whole numbers again (for dictionaries the game keeps as they are, such as letters).
static func ints(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			return int(v) if v == floorf(v) and absf(v) < 9.0e15 else v
		TYPE_DICTIONARY:
			var d: Dictionary = {}
			for k in v:
				d[k] = ints(v[k])
			return d
		TYPE_ARRAY:
			return (v as Array).map(func(item) -> Variant: return ints(item))
	return v

# For dictionaries whose values keep their types (the landing site, the vessels' start): a vector says what it is.
static func tag(v: Variant) -> Variant:
	match typeof(v):
		TYPE_VECTOR2:
			return {"~v2": [plain(v.x), plain(v.y)]}
		TYPE_VECTOR2I:
			return {"~v2i": [v.x, v.y]}
		TYPE_STRING_NAME:
			return {"~sn": String(v)}
		TYPE_RECT2:
			return {"~r2": plain(v)}
		TYPE_DICTIONARY:
			var d: Dictionary = {}
			for k in v:
				d[str(k)] = tag(v[k])
			return d
		TYPE_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_INT32_ARRAY:
			var a: Array = []
			for item in v:
				a.append(tag(item))
			return a
	return plain(v)

static func untag(v: Variant) -> Variant:
	match typeof(v):
		TYPE_DICTIONARY:
			if v.size() == 1:
				if v.has("~v2"):
					return vec(v["~v2"])
				if v.has("~v2i"):
					return veci(v["~v2i"])
				if v.has("~sn"):
					return StringName(v["~sn"])
				if v.has("~r2"):
					return rect(v["~r2"])
			var d: Dictionary = {}
			for k in v:
				d[k] = untag(v[k])
			return d
		TYPE_ARRAY:
			return (v as Array).map(func(item) -> Variant: return untag(item))
		TYPE_FLOAT:
			return ints(v)
	return v

static func text_of(state: Dictionary) -> String:
	return JSON.stringify(state, "\t", true, true)

# --- Writing --------------------------------------------------------------------------------------------------------------

static func _remove_folder(path: String) -> void:
	var d: DirAccess = DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(path)

# Writes one save. `state` must be plain (see plain()) and not touched by anybody else while this runs (it may run on a thread). `header`: name, day, time, colonists, place.
# {"ok", "error", "bytes", "ms"}
static func write(slot: String, state: Dictionary, header: Dictionary, thumb: Image = null) -> Dictionary:
	var t0: int = Time.get_ticks_usec()
	var text: String = text_of(state)
	var target: String = slot_dir(slot)
	var temp: String = target + ".new"
	var backup: String = target + ".bak"
	if DirAccess.make_dir_recursive_absolute(temp) != OK and not DirAccess.dir_exists_absolute(temp):
		return {"ok": false, "error": "The save folder cannot be made.", "bytes": 0, "ms": 0.0}
	var head: Dictionary = header.duplicate()
	head["save_version"] = SAVE_VERSION
	head["game_version"] = GAME_VERSION
	var bytes: PackedByteArray = text.to_utf8_buffer()
	head["state_bytes"] = bytes.size()
	head["state_md5"] = text.md5_text()
	if not _put(temp + "/state.json", text) or not _put(temp + "/header.json", JSON.stringify(head, "\t", true, true)):
		_remove_folder(temp)
		return {"ok": false, "error": "The save could not be written (is the disk full?).", "bytes": 0, "ms": 0.0}
	if thumb != null:
		thumb.save_png(temp + "/thumb.png")
	# (read back before the old save is moved aside)
	if FileAccess.get_file_as_string(temp + "/state.json").md5_text() != head["state_md5"]:
		_remove_folder(temp)
		return {"ok": false, "error": "The save did not read back as written.", "bytes": 0, "ms": 0.0}
	if DirAccess.dir_exists_absolute(target):
		# (a broken save never replaces a good backup)
		if bool(inspect_folder(target)["ok"]):
			_remove_folder(backup)
			if DirAccess.rename_absolute(target, backup) != OK:
				return {"ok": false, "error": "The previous save could not be moved aside.", "bytes": 0, "ms": 0.0}
		else:
			_remove_folder(target)
	if DirAccess.rename_absolute(temp, target) != OK:
		return {"ok": false, "error": "The new save could not be put in place.", "bytes": 0, "ms": 0.0}
	return {"ok": true, "error": "", "bytes": bytes.size(), "ms": float(Time.get_ticks_usec() - t0) / 1000.0}

# (what the writing thread runs: the state as WorldSaver.capture(world, false) gave it. Making the file's form of it is the larger part of reading a big world.)
static func write_captured(slot: String, captured: Dictionary, header: Dictionary, thumb: Image = null) -> Dictionary:
	var t0: int = Time.get_ticks_usec()
	var report: Dictionary = write(slot, plain(captured), header, thumb)
	report["ms"] = float(Time.get_ticks_usec() - t0) / 1000.0
	return report

static func _put(path: String, text: String) -> bool:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	var ok: bool = f.get_error() == OK
	f.close()
	return ok

# --- Reading --------------------------------------------------------------------------------------------------------------

static func _parse(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		return null
	return json.data

# The parts a state file must have.
const REQUIRED: Array[String] = ["world", "chunks", "colonists", "player", "colony", "clock"]

# What a save folder holds: {"ok", "error", "header", "newer", "state"}: the state file is checked against the header's checksum, read, and looked over for its parts.
static func inspect_folder(path: String) -> Dictionary:
	var head: Variant = _parse(path + "/header.json")
	if not (head is Dictionary) or not head.has("save_version"):
		return {"ok": false, "error": "This save is damaged: its header cannot be read.", "header": {}, "newer": false}
	if int(head["save_version"]) > SAVE_VERSION:
		return {"ok": false, "error": "This save was made by a newer version of the game (save version %d; this game reads up to %d)." % [int(head["save_version"]), SAVE_VERSION], "header": head, "newer": true}
	if not FileAccess.file_exists(path + "/state.json"):
		return {"ok": false, "error": "This save is damaged: the state file is missing.", "header": head, "newer": false}
	var text: String = FileAccess.get_file_as_string(path + "/state.json")
	if text.md5_text() != String(head.get("state_md5", "")):
		return {"ok": false, "error": "This save is damaged: the state file does not match its header.", "header": head, "newer": false}
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return {"ok": false, "error": "This save is damaged: the state file cannot be read.", "header": head, "newer": false}
	var missing: Array = REQUIRED.filter(func(k) -> bool: return not (json.data as Dictionary).has(k))
	if not missing.is_empty():
		return {"ok": false, "error": "This save is damaged: parts of it are missing (%s)." % ", ".join(missing), "header": head, "newer": false}
	return {"ok": true, "error": "", "header": head, "newer": false, "state": json.data}

# A slot as the menu shows it: {"slot", "exists", "ok", "error", "header", "backup"} ("backup": the one kept from before is whole and can be loaded instead).
static func describe(slot: String) -> Dictionary:
	var target: String = slot_dir(slot)
	var exists: bool = DirAccess.dir_exists_absolute(target)
	var backup: bool = DirAccess.dir_exists_absolute(target + ".bak") and bool(inspect_folder(target + ".bak")["ok"])
	if not exists:
		return {"slot": slot, "exists": backup, "ok": false, "error": "This save is missing; the one before it is kept." if backup else "", "header": {}, "backup": backup}
	var r: Dictionary = inspect_folder(target)
	return {"slot": slot, "exists": true, "ok": r["ok"], "error": r["error"], "header": r["header"], "backup": backup}

# The newest save that can be loaded ("" when there is none): what Continue loads.
static func newest() -> String:
	var best: String = ""
	var best_time: float = -1.0
	for slot in slots():
		var d: Dictionary = describe(slot)
		if bool(d["ok"]) and float(d["header"].get("saved_at", 0.0)) > best_time:
			best_time = float(d["header"].get("saved_at", 0.0))
			best = slot
	return best

# The state of a slot (or of its backup), brought up to this version: {"ok", "error", "header", "state"}.
static func read(slot: String, from_backup: bool = false) -> Dictionary:
	var path: String = slot_dir(slot) + (".bak" if from_backup else "")
	if not DirAccess.dir_exists_absolute(path):
		return {"ok": false, "error": "There is no save here.", "header": {}, "state": {}}
	var r: Dictionary = inspect_folder(path)
	if not bool(r["ok"]):
		return {"ok": false, "error": r["error"], "header": r["header"], "state": {}}
	var up: Dictionary = _migrate(r["state"], int(r["header"]["save_version"]))
	if not bool(up["ok"]):
		return {"ok": false, "error": up["error"], "header": r["header"], "state": {}}
	return {"ok": true, "error": "", "header": r["header"], "state": up["state"]}

static func delete(slot: String) -> void:
	for suffix in ["", ".bak", ".new"]:
		_remove_folder(slot_dir(slot) + suffix)

# --- Older saves ----------------------------------------------------------------------------------------------------------

# One step at a time, from the save's version to this one. (Version 1 is the first: nothing to migrate yet. A new version adds `1: state = migrate_v1_to_v2(state)` here.)
static func _migrate(state: Dictionary, from_version: int) -> Dictionary:
	if from_version < 1:
		return {"ok": false, "error": "This save is damaged: its version is not known.", "state": state}
	var v: int = from_version
	while v < SAVE_VERSION:
		match v:
			1:
				state = migrate_v1_to_v2(state)
			_:
				return {"ok": false, "error": "This save is too old to be read.", "state": state}
		v += 1
	state["save_version"] = SAVE_VERSION
	return {"ok": true, "error": "", "state": state}

static func migrate_v1_to_v2(state: Dictionary) -> Dictionary:
	return state
