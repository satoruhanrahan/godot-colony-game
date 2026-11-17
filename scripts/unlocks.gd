extends Node

# THE UNLOCK REGISTRY (an autoload: Unlocks.is_unlocked("star_mining")). One id per campaign star ("star_mining" now; "star_<name>" for the other industry stars later: a new entry in
# data/unlocks.json and a call to Unlocks.unlock(id) from the campaign, no code changes). Per id (data/unlocks.json): a display name, the text shown ONCE when it is unlocked
# (reveal_text), the words that must never reach the player while it is locked ("words": the self-check and the bug-bash search every UI string for them), and what it unlocks:
# "buildables" (building type names), "items" (item ids), "forge_rows" (rows of the Forge panel), "recipes" (recipe ids).
#
# HIDDEN MEANS ABSENT. A thing listed under a LOCKED star is not shown anywhere: not in the build menu, the Forge panel, the toolbox, a tooltip, a log or a letter, as if it did not
# exist (no greyed card, no "needs the star" text). The check is ONE function per kind - hides_building / hides_item / hides_row / hides_recipe - and every list asks it; audit_line()
# says what is hidden right now (printed at start-up, on every change and by the debug key).
#
# THE CAMPAIGN HOOK: when the Mining star is returned home the campaign calls   Unlocks.unlock("star_mining")   (nothing in normal play calls it yet; find "CAMPAIGN HOOK" below). The
# reveal message, the "New" markers on the new build menu cards and the Forge row and the chime all follow from that one call. DEBUG (debug builds only): Ctrl+K toggles star_mining.
# Saved with the game (save_state / load_state: Colony.workshop_state carries it); loading an unlocked game shows no message again.

signal changed
signal unlocked(id: String)
signal locked(id: String)

const DATA_PATH: String = "res://data/unlocks.json"
const GROUPS: Array[String] = ["buildables", "items", "forge_rows", "recipes"]

var data: Dictionary = {}
var state: Dictionary = {}
var revealed: Dictionary = {}
# "build:Bloomery", "forge:forge_bloom": things that appeared and have not been looked at yet (the "New" marker).
var new_marks: Dictionary = {}
var last_reveal_text: String = ""
var reveals_shown: int = 0
var toast_node: Control = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("unlocks")
	load_data()
	if OS.is_debug_build():
		print(audit_line())

func load_data() -> void:
	data = {}
	if not FileAccess.file_exists(DATA_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if parsed is Dictionary:
		for id in parsed:
			if not String(id).begins_with("_") and parsed[id] is Dictionary:
				data[String(id)] = parsed[id]

# --- The state ------------------------------------------------------------------------------------------------------------------------------------

func is_unlocked(id: String) -> bool:
	return bool(state.get(id, false))

# CAMPAIGN HOOK: the campaign calls this when the star is returned home (Unlocks.unlock("star_mining")). Shows the reveal message once, marks the new things "New", plays the chime.
func unlock(id: String, announce: bool = true) -> void:
	if is_unlocked(id):
		return
	state[id] = true
	var entry: Dictionary = data.get(id, {})
	var things: Dictionary = entry.get("unlocks", {})
	for name_text in things.get("buildables", []):
		new_marks["build:%s" % name_text] = true
	for row in things.get("forge_rows", []):
		new_marks["forge:%s" % row] = true
	unlocked.emit(id)
	changed.emit()
	if announce and not bool(revealed.get(id, false)) and String(entry.get("reveal_text", "")) != "":
		revealed[id] = true
		_reveal(String(entry["reveal_text"]))
	if OS.is_debug_build():
		print(audit_line())

# Debug (and tests): locks it again. What was built stays in the world (it cannot be started), the "New" markers go (the revealed flag stays: the message is shown once).
func lock(id: String) -> void:
	if not is_unlocked(id):
		return
	state.erase(id)
	var things: Dictionary = data.get(id, {}).get("unlocks", {})
	for name_text in things.get("buildables", []):
		new_marks.erase("build:%s" % name_text)
	for row in things.get("forge_rows", []):
		new_marks.erase("forge:%s" % row)
	# (the reveal message goes with it: it must not stay on screen while the star is locked)
	if toast_node != null and is_instance_valid(toast_node):
		toast_node.queue_free()
	toast_node = null
	locked.emit(id)
	changed.emit()
	if OS.is_debug_build():
		print(audit_line())

func toggle(id: String) -> bool:
	if is_unlocked(id):
		lock(id)
	else:
		unlock(id)
	return is_unlocked(id)

func display_name(id: String) -> String:
	return String(data.get(id, {}).get("name", id))

func reveal_text(id: String) -> String:
	return String(data.get(id, {}).get("reveal_text", ""))

func ids() -> Array:
	return data.keys()

# --- Hidden means absent: the one check every list asks -------------------------------------------------------------------------------------------

func _hidden(group: String, thing: String) -> bool:
	for id in data:
		if not is_unlocked(id) and (data[id].get("unlocks", {}).get(group, []) as Array).has(thing):
			return true
	return false

func hides_building(type_name: String) -> bool:
	return _hidden("buildables", type_name)

func hides_item(kind: StringName) -> bool:
	return _hidden("items", String(kind))

func hides_row(row: String) -> bool:
	return _hidden("forge_rows", row)

func hides_recipe(recipe: String) -> bool:
	return _hidden("recipes", recipe)

# Everything hidden now: {group: [names]} (only the groups that have something).
func hidden_things() -> Dictionary:
	var out: Dictionary = {}
	for id in data:
		if is_unlocked(id):
			continue
		var things: Dictionary = data[id].get("unlocks", {})
		for group in GROUPS:
			for name_text in things.get(group, []):
				if not out.has(group):
					out[group] = []
				if not (out[group] as Array).has(name_text):
					(out[group] as Array).append(name_text)
	return out

func audit_line() -> String:
	var hidden: Dictionary = hidden_things()
	var parts: PackedStringArray = []
	for group in GROUPS:
		if hidden.has(group):
			parts.append("%s [%s]" % [group, ", ".join(PackedStringArray(hidden[group]))])
	var states: PackedStringArray = []
	for id in data:
		states.append("%s %s" % [id, "unlocked" if is_unlocked(id) else "locked"])
	return "UNLOCKS audit: %s; hidden now: %s" % [", ".join(states), "nothing" if parts.is_empty() else "; ".join(parts)]

# The words that must not appear in any UI string while something is locked (lower case).
func hidden_words() -> PackedStringArray:
	var out: PackedStringArray = []
	for id in data:
		if is_unlocked(id):
			continue
		for w in data[id].get("words", []):
			if not out.has(String(w).to_lower()):
				out.append(String(w).to_lower())
		for group in ["buildables", "forge_rows"]:
			for name_text in data[id].get("unlocks", {}).get(group, []):
				var low: String = String(name_text).to_lower()
				if group == "buildables" and not out.has(low):
					out.append(low)
	return out

# The first hidden word a text contains ("" when it is clean).
func leak_in(text: String) -> String:
	var low: String = text.to_lower()
	for w in hidden_words():
		if low.contains(w):
			return w
	return ""

# Every text a player could be shown, found in the UI trees given (labels, buttons, tooltips, rich text): [{"text", "word", "where"}] for each one that holds a hidden word.
func find_leaks(roots: Array, extra: Array = []) -> Array:
	var out: Array = []
	if hidden_words().is_empty():
		return out
	for root in roots:
		if root != null and is_instance_valid(root):
			_scan(root, out)
	for e in extra:
		var w: String = leak_in(String(e["text"]))
		if w != "":
			out.append({"text": String(e["text"]), "word": w, "where": String(e.get("where", "?"))})
	return out

func _scan(node: Node, out: Array) -> void:
	var texts: PackedStringArray = []
	if node is Label:
		texts.append(node.text)
	elif node is BaseButton and "text" in node:
		texts.append(node.text)
	elif node is RichTextLabel:
		texts.append(node.text)
	if node is Control and node.tooltip_text != "":
		texts.append(node.tooltip_text)
	for t in texts:
		var w: String = leak_in(t)
		if w != "":
			out.append({"text": t, "word": w, "where": str(node.get_path())})
	for child in node.get_children():
		_scan(child, out)

# Things of a locked star that exist in the world (in a game that never had the star unlocked there must be none): ground items, crate contents, what the hands hold, blueprints and
# finished buildings of a hidden type. [{"what", "where"}].
func world_leaks(tree: SceneTree) -> Array:
	var out: Array = []
	for it in tree.get_nodes_in_group("ground_items"):
		if is_instance_valid(it) and not it.is_queued_for_deletion() and hides_item(it.kind):
			out.append({"what": "item %s" % it.kind, "where": str(it.global_position)})
	for crate in tree.get_nodes_in_group("crates"):
		if is_instance_valid(crate) and not crate.is_queued_for_deletion():
			for kind in crate.contents:
				if int(crate.contents[kind]) > 0 and hides_item(StringName(kind)):
					out.append({"what": "%d %s in a crate" % [int(crate.contents[kind]), kind], "where": str(crate.global_position)})
	var player: Node = tree.get_first_node_in_group("player")
	if player != null and hides_item(player.hands.kind):
		out.append({"what": "%s in the player's hands" % player.hands.kind, "where": "player"})
	for b in tree.get_nodes_in_group("buildings"):
		if is_instance_valid(b) and not b.is_queued_for_deletion() and b.building_type != null and hides_building(b.building_type.type_name):
			out.append({"what": "%s blueprint" % b.building_type.type_name, "where": str(b.global_position)})
	for fw in tree.get_nodes_in_group("fire_works"):
		if is_instance_valid(fw) and not fw.is_queued_for_deletion():
			out.append({"what": "%s building" % fw.display_title(), "where": str(fw.global_position)})
	return out

# --- "New" markers: a thing that appeared with an unlock shows "New" until it has been looked at ----------------------------------------------------

func is_new(mark: String) -> bool:
	return bool(new_marks.get(mark, false))

func seen(mark: String) -> void:
	new_marks.erase(mark)

func new_count() -> int:
	return new_marks.size()

# --- Saving ---------------------------------------------------------------------------------------------------------------------------------------

func save_state() -> Dictionary:
	return {"unlocked": state.keys(), "revealed": revealed.keys(), "new": new_marks.keys()}

func load_state(d: Dictionary) -> void:
	state.clear()
	revealed.clear()
	new_marks.clear()
	for id in d.get("unlocked", []):
		state[String(id)] = true
	for id in d.get("revealed", []):
		revealed[String(id)] = true
	for m in d.get("new", []):
		new_marks[String(m)] = true
	changed.emit()
	if OS.is_debug_build():
		print(audit_line())

# --- The reveal: a one-time message in the pixel UI and a chime -----------------------------------------------------------------------------------

func _reveal(text: String) -> void:
	last_reveal_text = text
	reveals_shown += 1
	AudioManager.play_ui("reveal_chime")
	if toast_node != null and is_instance_valid(toast_node):
		toast_node.queue_free()
	if Ui == null or Ui.over_root == null:
		return
	var panel := PanelContainer.new()
	panel.name = "RevealToast"
	panel.theme_type_variation = &"ParchmentPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.process_mode = Node.PROCESS_MODE_ALWAYS
	var label := Label.new()
	label.text = text
	label.theme_type_variation = &"InkLabel"
	label.add_theme_font_size_override("font_size", Ui.font_size("small") if Ui.has_method("font_size") else 14)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.custom_minimum_size.x = Ui.px(300)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(label)
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.0
	panel.anchor_bottom = 0.0
	panel.offset_left = -Ui.px(160)
	panel.offset_right = Ui.px(160)
	panel.offset_top = Ui.px(70)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	Ui.over_root.add_child(panel)
	toast_node = panel
	var tween: Tween = panel.create_tween().set_ignore_time_scale(true)
	panel.modulate.a = 0.0
	tween.tween_property(panel, "modulate:a", 1.0, 0.4)
	tween.tween_interval(6.5)
	tween.tween_property(panel, "modulate:a", 0.0, 0.8)
	tween.tween_callback(panel.queue_free)

# --- Debug ------------------------------------------------------------------------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if OS.is_debug_build() and event is InputEventKey and event.pressed and not event.echo and event.ctrl_pressed and event.keycode == KEY_K:
		# (the debug key shows the reveal message again each time it unlocks, so both states can be looked at; the campaign's own unlock() shows it once per game)
		if not is_unlocked("star_mining"):
			revealed.erase("star_mining")
		var now: bool = toggle("star_mining")
		print("UNLOCKS debug: star_mining is now %s" % ("unlocked" if now else "locked"))
		print(audit_line())
		var hud: Node = get_tree().get_first_node_in_group("hud")
		if hud != null:
			hud.say("Debug: star_mining %s" % ("unlocked" if now else "locked"))
		get_viewport().set_input_as_handled()
