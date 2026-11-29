class_name SavePanel
extends PanelContainer

# THE SAVE / LOAD PANEL, shown in the pause menu's place (pause_menu.gd): three manual slots and the autosave, each with its picture, name, game day, colonists, where the game stood and the real
# time. SAVE: a name (typed at the top), "Save here", and a second press to overwrite. LOAD: "Load" (or the earlier copy when the save is damaged) and "Delete", which asks first. Esc, "Back" or a
# click outside go back to the pause menu. The text scrolls when the window is too small.

signal back

var mode: String = "load"
var _scroll: ScrollContainer = null
var _box: VBoxContainer = null
var _rows: VBoxContainer = null
var _title: Label = null
var _name_row: HBoxContainer = null
var _name_edit: LineEdit = null
var _status: Label = null
# The slot a question is open about ("" none) and the question ("overwrite" / "delete").
var _asking: String = ""
var _question: String = ""
# What the rows offer now, for the self-check: {"slot": {"save": Button, "load": Button, ...}}.
var buttons: Dictionary = {}

func _init() -> void:
	theme_type_variation = &"DarkPanel"
	name = "SavePanel"

func _ready() -> void:
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", Ui.px(8))
	add_child(outer)
	var banner := PanelContainer.new()
	banner.theme_type_variation = &"Banner"
	outer.add_child(banner)
	_title = Label.new()
	_title.theme_type_variation = &"HeadingLabel"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_child(_title)
	_scroll = ScrollContainer.new()
	outer.add_child(_scroll)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", Ui.px(8))
	_box.custom_minimum_size.x = float(Ui.px(520))
	_scroll.add_child(_box)
	_name_row = HBoxContainer.new()
	_name_row.add_theme_constant_override("separation", Ui.px(8))
	_box.add_child(_name_row)
	var name_label := Label.new()
	name_label.text = "Name"
	_name_row.add_child(name_label)
	_name_edit = LineEdit.new()
	_name_edit.max_length = 28
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_row.add_child(_name_edit)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", Ui.px(6))
	_box.add_child(_rows)
	_status = Label.new()
	_status.theme_type_variation = &"BrassLabel"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = float(Ui.px(500))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_box.add_child(_status)
	outer.add_child(_button("Back", func() -> void: back.emit()))

func _button(text: String, action: Callable, disabled: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(0, Ui.px(32))
	b.disabled = disabled
	Ui.decorate_button(b)
	b.pressed.connect(action)
	return b

func open(new_mode: String) -> void:
	mode = new_mode
	_asking = ""
	_status.text = ""
	_title.text = "Save game" if mode == "save" else "Load game"
	_name_row.visible = mode == "save"
	if mode == "save":
		var clock: Node = get_tree().get_first_node_in_group("game_clock")
		_name_edit.text = "Day %d" % clock.day if clock != null else "At sea"
	visible = true
	refresh()

func message() -> String:
	return _status.text

func set_name_text(text: String) -> void:
	_name_edit.text = text

func refresh() -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	buttons.clear()
	for slot in SaveFiles.slots():
		_rows.add_child(_row(slot))

func _row(slot: String) -> Control:
	var d: Dictionary = SaveFiles.describe(slot)
	var head: Dictionary = d["header"]
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"DarkPanel"
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", Ui.px(8))
	frame.add_child(line)
	var picture := TextureRect.new()
	picture.custom_minimum_size = Vector2(Ui.px(80), Ui.px(45))
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var thumb: String = SaveFiles.slot_dir(slot) + "/thumb.png"
	if bool(d["ok"]) and FileAccess.file_exists(thumb):
		var image := Image.new()
		if image.load(thumb) == OK:
			picture.texture = ImageTexture.create_from_image(image)
	line.add_child(picture)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 0)
	line.add_child(text)
	var top := Label.new()
	top.theme_type_variation = &"BrassLabel"
	var title: String = SaveFiles.SLOT_TITLES[slot]
	top.text = title + (": %s" % head["name"] if head.has("name") and str(head["name"]) != title else "")
	top.clip_text = true
	top.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(top)
	var under := Label.new()
	under.add_theme_font_size_override("font_size", Ui.font_size("small"))
	under.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	under.custom_minimum_size.x = float(Ui.px(240))
	if bool(d["ok"]):
		var people: int = int(head.get("colonists", 0))
		var game: String = "Day %d %s, %d colonist%s" % [int(head.get("day", 0)), head.get("time", ""), people, "" if people == 1 else "s"] if int(head.get("day", 0)) > 0 else String(head.get("place", ""))
		under.text = "%s\nSaved %s" % [game, head.get("saved_text", "")]
	elif bool(d["exists"]):
		under.text = String(d["error"])
		under.add_theme_color_override("font_color", Color(1.0, 0.62, 0.45))
	else:
		under.text = "Empty"
	text.add_child(under)
	var actions := VBoxContainer.new()
	actions.add_theme_constant_override("separation", Ui.px(3))
	line.add_child(actions)
	buttons[slot] = {}
	if _asking == slot:
		var ask := Label.new()
		ask.add_theme_font_size_override("font_size", Ui.font_size("small"))
		ask.text = "Overwrite it?" if _question == "overwrite" else "Delete it for good?"
		actions.add_child(ask)
		var yes: Button = _button("Yes, overwrite" if _question == "overwrite" else "Yes, delete", func() -> void: _answer(slot, true))
		var no: Button = _button("Cancel", func() -> void: _answer(slot, false))
		actions.add_child(yes)
		actions.add_child(no)
		buttons[slot] = {"yes": yes, "no": no}
		return frame
	if mode == "save":
		if slot == SaveFiles.AUTO_SLOT:
			var note := Label.new()
			note.add_theme_font_size_override("font_size", Ui.font_size("small"))
			note.text = "Written by the game"
			actions.add_child(note)
		else:
			var save_button: Button = _button("Save here", func() -> void: _press_save(slot))
			actions.add_child(save_button)
			buttons[slot]["save"] = save_button
	else:
		var load_button: Button = _button("Load", func() -> void: _load(slot, false), not bool(d["ok"]))
		actions.add_child(load_button)
		buttons[slot]["load"] = load_button
		if not bool(d["ok"]) and bool(d["backup"]):
			var older: Button = _button("Load earlier copy", func() -> void: _load(slot, true))
			actions.add_child(older)
			buttons[slot]["backup"] = older
	if bool(d["exists"]):
		var delete_button: Button = _button("Delete", func() -> void: _ask(slot, "delete"))
		actions.add_child(delete_button)
		buttons[slot]["delete"] = delete_button
	return frame

func _ask(slot: String, question: String) -> void:
	_asking = slot
	_question = question
	refresh()

func _answer(slot: String, yes: bool) -> void:
	_asking = ""
	if yes:
		if _question == "overwrite":
			_save(slot)
			return
		SaveFiles.delete(slot)
		_status.text = "%s deleted." % SaveFiles.SLOT_TITLES[slot]
	refresh()

func _press_save(slot: String) -> void:
	if bool(SaveFiles.describe(slot)["exists"]):
		_ask(slot, "overwrite")
	else:
		_save(slot)

func _save(slot: String) -> void:
	var text: String = _name_edit.text.strip_edges()
	if text == "":
		text = SaveFiles.SLOT_TITLES[slot]
	var r: Dictionary = SaveSystem.save(SaveSystem.current_world(get_tree()), slot, text, true)
	_status.text = "Game saved to %s." % SaveFiles.SLOT_TITLES[slot] if bool(r.get("ok", false)) else String(r.get("error", "The game could not be saved."))
	refresh()

func _load(slot: String, from_backup: bool) -> void:
	var why: String = SaveSystem.load_slot(get_tree(), slot, from_backup)
	if why != "":
		_status.text = why
		refresh()

func _process(_delta: float) -> void:
	if visible and _scroll != null:
		Ui.fit_scroll(self, _scroll, _box)
		reset_size()
