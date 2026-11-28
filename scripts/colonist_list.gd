class_name ColonistList
extends Node

# THE COLONIST LIST: a scrolling list of everybody alive and ashore (name, a small swatch of his hat and pants colours, his role, stance and what he is doing; "no bed" when he
# has none, "going home" / "wants to go home" for the ship). Selecting one (a click on his row, or a click on him in the world while the list is open, or E on him) shows his
# own orders beside the list: the existing Orders panel for that colonist, docked (OrdersPanel.open_docked), so role buttons, stance, designation modes and "Send home" all
# act on the selected colonist only. Esc closes the orders panel first, then the list. It does not pause the game.

var colony: Node = null
var is_open: bool = false
var _root: Control = null
var _panel: PanelContainer = null
var _scroll: ScrollContainer = null
var _rows_box: VBoxContainer = null
var _title: Label = null
var _rows: Dictionary = {}
var _signature: String = ""
var _swatches: Dictionary = {}
var _refresh_left: float = 0.0
var click_outside: PanelClickOutside = null

# Every part of the open panel in window pixels: the list, the orders panel beside it, and the Colonists button (it toggles the list itself).
func screen_rects() -> Array:
	var out: Array = []
	if is_instance_valid(_panel):
		out.append(Rect2(_panel.position, _panel.size))
	if colony != null and colony.selected != null and is_instance_valid(colony.selected) and colony.selected.orders_panel != null:
		var r: Rect2 = colony.selected.orders_panel.screen_rect()
		if r.size != Vector2.ZERO:
			out.append(r)
	var button: Node = Ui.menu_root.find_child("ColonistsButton", true, false) if Ui.menu_root != null else null
	if button is Control and button.visible:
		out.append(button.get_global_rect())
	return out

func setup(owner_colony: Node) -> void:
	colony = owner_colony
	Ui.register_closable(Callable(self, "is_panel_open"), Callable(self, "close"), "the colonist list", Ui.TIER_PANEL)
	# a click outside the list and its orders closes them (a colonist in the world is selected instead; a HUD button does its own thing)
	click_outside = PanelClickOutside.attach(self, Callable(self, "is_panel_open"), Callable(self, "screen_rects"), Callable(self, "close"), Callable(self, "select"))

func is_panel_open() -> bool:
	return is_open

func _exit_tree() -> void:
	if is_instance_valid(_root):
		_root.queue_free()

# The screen rectangle of the list (the orders panel docks to its right).
func panel_rect() -> Rect2:
	if not is_instance_valid(_panel):
		return Rect2()
	return Rect2(_panel.position, _panel.size)

func open(select_this: Node = null) -> void:
	if not is_open:
		is_open = true
		Ui.sfx("ui_open")
		_build()
	if select_this != null:
		select(select_this)
	elif colony.selected == null or not is_instance_valid(colony.selected):
		_select_first()
	else:
		select(colony.selected)

func close() -> void:
	if not is_open:
		return
	is_open = false
	Ui.sfx("ui_close")
	for c in colony.colonists:
		if is_instance_valid(c) and c.orders_panel != null and c.orders_panel.is_open and c.orders_panel.docked:
			c.orders_panel.close()
	if is_instance_valid(_root):
		_root.queue_free()
	_root = null
	_panel = null
	_rows.clear()
	_signature = ""

func toggle() -> void:
	if is_open:
		close()
	else:
		open()

func _select_first() -> void:
	for c in colony.colonists:
		if is_instance_valid(c) and not c.dead:
			select(c)
			return

# Selects a colonist: his orders open beside the list (and the last one's close).
func select(c: Node) -> void:
	if c == null or not is_instance_valid(c) or c.dead:
		return
	if colony.selected != null and is_instance_valid(colony.selected) and colony.selected != c and colony.selected.orders_panel != null:
		colony.selected.orders_panel.close()
	colony.selected = c
	# (he stops for 3 s, the step in hand finished first, so the panel opens on a still colonist)
	c.select_stop()
	if c.orders_panel != null:
		if not c.orders_panel.is_open:
			c.orders_panel.open_docked(self)
	_signature = ""

func _label(text: String, variation: StringName = &"DimLabel", width: float = 0.0) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = variation
	label.add_theme_font_size_override("font_size", Ui.font_size("small"))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if width > 0.0:
		label.custom_minimum_size.x = float(Ui.px(width))
	return label

func _build() -> void:
	_root = Control.new()
	_root.name = "ColonistList"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Ui.menu_root.add_child(_root)
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"DarkPanel"
	_root.add_child(_panel)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", Ui.px(6))
	_panel.add_child(outer)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", Ui.px(6))
	outer.add_child(top)
	var banner := PanelContainer.new()
	banner.theme_type_variation = &"Banner"
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(banner)
	_title = Label.new()
	_title.theme_type_variation = &"HeadingLabel"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_child(_title)
	var close_button := Button.new()
	close_button.text = "X"
	close_button.name = "Close"
	close_button.focus_mode = Control.FOCUS_NONE
	close_button.custom_minimum_size = Vector2(Ui.px(40), Ui.px(40))
	Ui.decorate_button(close_button)
	close_button.pressed.connect(close)
	top.add_child(close_button)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	outer.add_child(_scroll)
	_rows_box = VBoxContainer.new()
	_rows_box.add_theme_constant_override("separation", Ui.px(3))
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_rows_box)

func _swatch(c: Node) -> Texture2D:
	var p: CharacterPalette = c.palette
	var key: String = "%s/%s" % [p.hat_color.to_html(false), p.pants_color.to_html(false)] if p != null else "none"
	if not _swatches.has(key):
		var img := Image.create(10, 10, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		var hat: Color = p.hat_color if p != null else Color.GRAY
		var pants: Color = p.pants_color if p != null else Color.GRAY
		for y in 10:
			for x in 10:
				var edge: bool = x == 0 or y == 0 or x == 9 or y == 9
				img.set_pixel(x, y, Color(0.1, 0.07, 0.05) if edge else (hat if y < 5 else pants))
		_swatches[key] = ImageTexture.create_from_image(img)
	return _swatches[key]

func role_text(c: Node) -> String:
	var names: Array = []
	for r in c.orders.roles:
		names.append(c.Orders.ROLE_NAMES[r])
	return ", ".join(names) if not names.is_empty() else "no role"

func _row_text(c: Node) -> String:
	var tags: Array = []
	if c.fear != null and c.fear.active:
		tags.append("frightened")
	if c.home == null:
		tags.append("no bed")
	if c.leave_ordered:
		tags.append("going home")
	elif c.wants_leave and not c.is_friend:
		tags.append("wants to go home")
	var bg: String = "" if c.background == &"none" else " (%s)" % SettlerData.background(c.background)["label"].trim_prefix("a ")
	var text: String = "%s%s: %s, %s\n%s" % [c.display_name, bg, role_text(c), c.orders.name_now(), c.status_text()]
	if not tags.is_empty():
		text += "  [%s]" % ", ".join(tags)
	return text

func _process(delta: float) -> void:
	if not is_open or not is_instance_valid(_panel):
		return
	_title.text = "Colonists (%d)" % colony.colonists.size()
	# rebuild when the people change; refresh the texts a few times a second
	var sig: String = ""
	for c in colony.colonists:
		if is_instance_valid(c):
			sig += "%d," % c.get_instance_id()
	if sig != _signature:
		_signature = sig
		_rebuild_rows()
	_refresh_left -= delta
	if _refresh_left <= 0.0:
		_refresh_left = 0.25
		for c in _rows:
			if is_instance_valid(c) and is_instance_valid(_rows[c]):
				_rows[c].text = _row_text(c)
				_rows[c].set_pressed_no_signal(colony.selected == c)
	_place()

func _rebuild_rows() -> void:
	for child in _rows_box.get_children():
		child.queue_free()
	_rows.clear()
	for c in colony.colonists:
		if not is_instance_valid(c):
			continue
		var row := Button.new()
		row.name = "Row_%s" % c.display_name
		row.toggle_mode = true
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.icon = _swatch(c)
		row.focus_mode = Control.FOCUS_NONE
		row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		row.add_theme_font_size_override("font_size", Ui.font_size("small"))
		row.custom_minimum_size = Vector2(Ui.px(330), Ui.px(44))
		row.text = _row_text(c)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		Ui.decorate_button(row)
		row.pressed.connect(select.bind(c))
		_rows_box.add_child(row)
		_rows[c] = row

func _place() -> void:
	if not is_instance_valid(_panel):
		return
	var screen: Vector2 = Ui.screen_size()
	var content: float = _rows_box.get_combined_minimum_size().y
	_scroll.custom_minimum_size = Vector2(_rows_box.get_combined_minimum_size().x + float(Ui.px(10)), minf(content, maxf(float(Ui.px(120)), screen.y * 0.62 - float(Ui.px(60)))))
	_panel.reset_size()
	var size: Vector2 = _panel.get_combined_minimum_size()
	_panel.size = size
	_panel.position = Vector2(float(Ui.px(8)), float(Ui.px(48)))

# (a click on a colonist in the world while the list is open selects him: PanelClickOutside calls select() with him, and keeps the list open)

func colonist_at_mouse() -> Node:
	var cam: Camera2D = get_viewport().get_camera_2d()
	if cam == null:
		return null
	var m: Vector2 = get_viewport().get_canvas_transform().affine_inverse() * get_viewport().get_mouse_position()
	var best: Node = null
	var best_d: float = INF
	for c in colony.colonists:
		if not is_instance_valid(c) or c.dead or not c.visible:
			continue
		if Rect2(c.global_position + Vector2(-8, -18), Vector2(16, 20)).has_point(m):
			var d: float = c.global_position.distance_to(m)
			if d < best_d:
				best_d = d
				best = c
	return best
