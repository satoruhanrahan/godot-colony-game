extends Node

# The crate's inventory panel (a child of the crate), in the same style and with the same rules as the toolbox's:
#  - E on a crate, or a click on it, opens the panel (title "Crate", how full it is), whatever is in the hands, listing what is inside as framed slots (the item's picture, its name and
#    count, its number). Click a slot, or press its number, to take ONE: it goes to the hands exactly as if picked up; with something the crate takes already in the hands it is a SWAP
#    (one thing at a time); a tool is put away or set down first, as with any pickup; with planks or the saw blade it says "Hands full". The panel then closes by itself. Berries picked with an empty basket in hand fill the basket.
#  - While something the crate takes is in the hands there is a button at the bottom, "Put away [item]" ("Pour berries" for a basket with berries). It stores it and the panel closes.
#  - The X, Esc, E again, a click outside, or walking away closes it. It does not pause the game. The lid stands open while it is up.
# What moves in and out is MainCharacter.crate_take / crate_put; what is inside is the crate's own state (crate.gd).

const Items = preload("res://scripts/items.gd")
const GroundPlacement = preload("res://scripts/ground_placement.gd")
const COLUMNS: int = 4
# Walking further than this from the crate closes the panel (as the toolbox's).
const CLOSE_DISTANCE_PX: float = 96.0

var crate: Node2D
var is_open: bool = false

var _root: Control
var _panel: PanelContainer
var _scroll: ScrollContainer
var _body: VBoxContainer
var _fill_label: Label
var _close_button: Button
var _put_button: Button
var _slot_nodes: Array = []
var _click_outside: PanelClickOutside = null

func setup(owner_crate: Node2D) -> void:
	crate = owner_crate
	Ui.register_closable(Callable(self, "is_panel_open"), Callable(self, "close"), "the crate panel", Ui.TIER_PANEL)

func is_panel_open() -> bool:
	return is_open

# The open panel in window pixels (for the click-outside helper).
func screen_rects() -> Array:
	return [Rect2(_panel.position, _panel.size)] if is_instance_valid(_panel) else []

func _exit_tree() -> void:
	if is_instance_valid(_click_outside):
		_click_outside.queue_free()
	if is_instance_valid(_root):
		_root.queue_free()

func open() -> void:
	if is_open:
		return
	is_open = true
	crate.hold_lid(true)
	_build()

func close() -> void:
	if not is_open:
		return
	is_open = false
	crate.hold_lid(false)
	if is_instance_valid(_click_outside):
		_click_outside.queue_free()
	_click_outside = null
	if is_instance_valid(_root):
		_root.queue_free()
	_root = null
	_panel = null
	_scroll = null
	_body = null
	_fill_label = null
	_close_button = null
	_put_button = null
	_slot_nodes.clear()

func _process(_delta: float) -> void:
	if not is_open:
		return
	var player: Node2D = get_tree().get_first_node_in_group("player")
	if player == null or player.global_position.distance_to(crate.global_position) > CLOSE_DISTANCE_PX:
		close()
		return
	if is_instance_valid(_panel):
		_refresh()
		_update_put_button()
		_place()

func _unhandled_input(event: InputEvent) -> void:
	if is_open and event is InputEventKey and event.pressed and not event.echo and event.keycode >= KEY_1 and event.keycode <= KEY_9:
		take_with_player(event.keycode - KEY_1)
		get_viewport().set_input_as_handled()

# The player takes one of what is in slot `index`. Returns "" or the message he was told.
func take_with_player(index: int) -> String:
	var player: Node = get_tree().get_first_node_in_group("player")
	var entries: Array = crate.entries()
	if player == null or index < 0 or index >= entries.size():
		return ""
	return _after(player.crate_take(crate, entries[index]))

# The button: stores (or pours) what he holds.
func put_with_player() -> String:
	var player: Node = get_tree().get_first_node_in_group("player")
	if player == null:
		return ""
	return _after(player.crate_put(crate))

# Done: the panel closes. Refused: it says why and stays.
func _after(msg: String) -> String:
	if msg != "":
		var hud: Node = get_tree().get_first_node_in_group("hud")
		if hud != null:
			hud.say(msg)
		return msg
	close()
	return msg

# --- The panel -----------------------------------------------------------------------------------------------------

func _label(text: String, variation: StringName) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if variation != &"":
		label.theme_type_variation = variation
	label.add_theme_font_size_override("font_size", Ui.font_size("small"))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.text = text
	return label

func _button(text: String, minimum: Vector2) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.custom_minimum_size = minimum
	Ui.decorate_button(button)
	return button

func _build() -> void:
	_root = Control.new()
	_root.name = "CratePanel"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Ui.menu_root.add_child(_root)
	# a click outside the panel closes it (the shared helper: the world's click is eaten, a HUD button still gets its own)
	_click_outside = PanelClickOutside.attach(self, Callable(self, "is_panel_open"), Callable(self, "screen_rects"), Callable(self, "close"))
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"DarkPanel"
	_root.add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", Ui.px(8))
	_panel.add_child(column)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", Ui.px(6))
	column.add_child(top)
	var banner := PanelContainer.new()
	banner.theme_type_variation = &"Banner"
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(banner)
	var title := Label.new()
	title.text = "Crate"
	title.theme_type_variation = &"HeadingLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_child(title)
	_close_button = _button("X", Vector2(Ui.px(40), Ui.px(40)))
	_close_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_close_button.pressed.connect(close)
	top.add_child(_close_button)
	# (everything under the title scrolls when the window is too small for it: Ui.fit_scroll)
	_scroll = ScrollContainer.new()
	column.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", Ui.px(8))
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_body)
	_fill_label = _label("", &"BrassLabel")
	_body.add_child(_fill_label)
	var grid := GridContainer.new()
	grid.columns = COLUMNS
	grid.add_theme_constant_override("h_separation", Ui.px(6))
	grid.add_theme_constant_override("v_separation", Ui.px(6))
	_body.add_child(grid)
	_slot_nodes.clear()
	for i in crate.capacity:
		var slot := PanelContainer.new()
		slot.theme_type_variation = &"SlotPanel"
		slot.custom_minimum_size = Vector2(Ui.px(132), Ui.px(104))
		slot.mouse_filter = Control.MOUSE_FILTER_STOP
		slot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		slot.mouse_entered.connect(func() -> void:
			Ui.sfx("ui_hover"))
		slot.gui_input.connect(_on_slot_input.bind(i))
		grid.add_child(slot)
		var box := VBoxContainer.new()
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.alignment = BoxContainer.ALIGNMENT_CENTER
		box.add_theme_constant_override("separation", Ui.px(2))
		slot.add_child(box)
		var holder := Control.new()
		holder.custom_minimum_size = Vector2(Ui.px(56), Ui.px(48))
		holder.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(holder)
		var icon := TextureRect.new()
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_SCALE
		holder.add_child(icon)
		var name_label := _label("", &"")
		box.add_child(name_label)
		var count_label := _label("", &"BrassLabel")
		box.add_child(count_label)
		_slot_nodes.append({"slot": slot, "holder": holder, "icon": icon, "name": name_label, "count": count_label})
	_put_button = _button("", Vector2(0, Ui.px(40)))
	_put_button.pressed.connect(put_with_player)
	_body.add_child(_put_button)
	_body.add_child(_label("Click a slot or press its number to take one. E or Esc closes.", &"DimLabel"))
	_refresh()
	_update_put_button()
	_panel.modulate.a = 0.0
	await get_tree().process_frame
	if is_instance_valid(_panel):
		_place()
		_panel.modulate.a = 1.0

func _on_slot_input(event: InputEvent, index: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and index < crate.entries().size():
		Ui.sfx("ui_click")
		take_with_player(index)

func _icon_of(kind: StringName) -> Texture2D:
	var tex: Texture2D = null
	if kind == &"berry":
		tex = load("res://sprites/berry.png")
	elif kind == &"basket":
		tex = load("res://sprites/basket.png")
	elif Items.KINDS.has(kind):
		tex = Items.texture(kind)
	if tex == null:
		return null
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = Rect2(GroundPlacement.used_rect(tex))
	return atlas

func _refresh() -> void:
	if not is_open or _slot_nodes.is_empty():
		return
	_fill_label.text = "%d of %d places filled" % [crate.total(), crate.capacity]
	var entries: Array = crate.entries()
	for i in _slot_nodes.size():
		var nodes: Dictionary = _slot_nodes[i]
		var icon: TextureRect = nodes["icon"]
		if i >= entries.size():
			icon.texture = null
			nodes["name"].text = ""
			nodes["count"].text = ""
			nodes["slot"].modulate = Color(1, 1, 1, 0.45)
			continue
		var entry: Dictionary = entries[i]
		if nodes.get("kind", &"") != entry["kind"] or icon.texture == null:
			nodes["kind"] = entry["kind"]
			var tex: Texture2D = _icon_of(entry["kind"])
			icon.texture = tex
			if tex != null:
				var box: Vector2 = nodes["holder"].custom_minimum_size
				var factor: float = float(maxi(1, floori(minf(box.x / tex.get_width(), box.y / tex.get_height()))))
				icon.size = tex.get_size() * factor
				icon.position = ((box - icon.size) * 0.5).round()
		nodes["name"].text = entry["label"]
		nodes["count"].text = ("%d   x%d" % [i + 1, entry["count"]]) if int(entry["count"]) > 1 else str(i + 1)
		nodes["slot"].modulate = Color.WHITE

# What the button would do now ("" = he holds nothing the crate takes: no button).
func put_text() -> String:
	var player: Node = get_tree().get_first_node_in_group("player")
	return "" if player == null else player.crate_put_text(crate)

func _update_put_button() -> void:
	if not is_instance_valid(_put_button):
		return
	var text: String = put_text()
	_put_button.visible = text != ""
	if text != "":
		_put_button.text = text

# Beside the crate on the screen, kept inside the window.
func _place() -> void:
	if not is_instance_valid(_panel):
		return
	Ui.fit_scroll(_panel, _scroll, _body)
	_panel.reset_size()
	var size: Vector2 = _panel.get_combined_minimum_size()
	_panel.size = size
	var at: Vector2 = Ui.to_screen(crate.get_viewport(), crate.global_position + Vector2(16, -10))
	var pos: Vector2 = (at + Vector2(float(Ui.px(24)), -size.y * 0.5)).round()
	var screen: Vector2 = Ui.screen_size()
	pos.x = clampf(pos.x, 6.0, maxf(6.0, screen.x - size.x - 6.0))
	pos.y = clampf(pos.y, 6.0, maxf(6.0, screen.y - size.y - 6.0))
	_panel.position = pos
