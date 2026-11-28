class_name LetterPanel
extends Node

# THE LETTER PANEL (screen-space pixel UI: res://ui/theme.tres, the pixel fonts, Ui.register_closable): sender, date (game day), the body of the letter, what the sender can
# send ("They can send 3: two farmers and a carpenter"), and a reply row with - and + (0 to the offer) and Send. The reply is editable only while the ship is docked and nothing
# has been sent; the older letters (the current one and the last 5) are read-only. Esc, the X or the Letters button close it (Esc is one of the Ui closables: it never
# reaches the pause menu while this is open).

var ship: Node = null
var is_open: bool = false
var shown: int = -1
var _root: Control = null
var _panel: PanelContainer = null
var _scroll: ScrollContainer = null
var _content: VBoxContainer = null
var _text_scroll: ScrollContainer = null
var _sender: Label
var _body: Label
var _offer: Label
var _status: Label
var _count: Label
var _minus: Button
var _plus: Button
var _send: Button
var _prev: Button
var _next: Button

func setup(manager: Node) -> void:
	ship = manager
	# (the panel runs while the game is stopped for the reading: its buttons, its sounds and its refresh)
	process_mode = Node.PROCESS_MODE_ALWAYS
	Ui.register_closable(Callable(self, "is_panel_open"), Callable(self, "close"), "the letter panel", Ui.TIER_PANEL)

func is_panel_open() -> bool:
	return is_open

func _exit_tree() -> void:
	if is_instance_valid(_root):
		_root.queue_free()

# Opens the panel on letter `index` (-1: the newest). False when there is no letter yet.
func open(index: int = -1) -> bool:
	if ship == null or ship.letters.is_empty():
		var hud: Node = get_tree().get_first_node_in_group("hud")
		if hud != null:
			hud.say("No letters yet.")
		return false
	if is_open:
		shown = (ship.letters.size() - 1) if index < 0 else clampi(index, 0, ship.letters.size() - 1)
		_refresh()
		return true
	is_open = true
	shown = (ship.letters.size() - 1) if index < 0 else clampi(index, 0, ship.letters.size() - 1)
	Ui.sfx("ui_open")
	_build()
	_refresh()
	# reading stops the game: time, people, growth, hunger, sleep, the ship and its dock timer
	Ui.reading_letter = true
	Ui.update_pause()
	return true

func close() -> void:
	if not is_open:
		return
	is_open = false
	Ui.sfx("ui_close")
	if is_instance_valid(_root):
		_root.queue_free()
	_root = null
	_panel = null
	# closing resumes where it was (unless the pause menu is up too)
	Ui.reading_letter = false
	Ui.update_pause()
	# (closed with no reply sent, while the ship is still alongside: a reminder)
	if ship != null and ship.state == ShipManager.State.DOCKED and not ship.reply_is_sent and ship.offer > 0:
		var hud: Node = get_tree().get_first_node_in_group("hud")
		if hud != null:
			hud.say("Reply before the ship sails")

func _label(text: String, variation: StringName = &"DimLabel", width: float = 0.0) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = variation
	label.add_theme_font_size_override("font_size", Ui.font_size("small"))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if width > 0.0:
		label.custom_minimum_size.x = float(Ui.px(width))
	return label

func _button(text: String, minimum: Vector2) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.custom_minimum_size = Vector2(Ui.px(minimum.x), Ui.px(minimum.y))
	Ui.decorate_button(button)
	return button

func _build() -> void:
	_root = Control.new()
	_root.name = "LetterPanel"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Ui.menu_root.add_child(_root)
	# (the letter takes the clicks while it is up: nothing is done behind it by accident)
	var catcher := Control.new()
	catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
	catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(catcher)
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
	var title := Label.new()
	title.text = "A letter"
	title.theme_type_variation = &"HeadingLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_child(title)
	var close_button := _button("X", Vector2(40, 40))
	close_button.name = "Close"
	close_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close_button.pressed.connect(close)
	top.add_child(close_button)
	# (everything under the title scrolls when the window is too small for it)
	_scroll = ScrollContainer.new()
	outer.add_child(_scroll)
	outer = VBoxContainer.new()
	outer.add_theme_constant_override("separation", Ui.px(6))
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(outer)
	_content = outer
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", Ui.px(6))
	outer.add_child(nav)
	_prev = _button("<", Vector2(34, 30))
	_prev.pressed.connect(_go.bind(-1))
	nav.add_child(_prev)
	_count = _label("", &"BrassLabel")
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav.add_child(_count)
	_next = _button(">", Vector2(34, 30))
	_next.pressed.connect(_go.bind(1))
	nav.add_child(_next)
	_sender = _label("", &"BrassLabel", 400)
	outer.add_child(_sender)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(Ui.px(420), Ui.px(215))
	outer.add_child(scroll)
	_text_scroll = scroll
	_body = _label("", &"DimLabel", 400)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_body)
	outer.add_child(HSeparator.new())
	_offer = _label("", &"BrassLabel", 400)
	outer.add_child(_offer)
	var reply_row := HBoxContainer.new()
	reply_row.add_theme_constant_override("separation", Ui.px(6))
	outer.add_child(reply_row)
	_minus = _button("-", Vector2(34, 34))
	_minus.name = "Minus"
	_minus.pressed.connect(_change.bind(-1))
	reply_row.add_child(_minus)
	var reply_label := _label("", &"BrassLabel")
	reply_label.name = "ReplyCount"
	reply_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	reply_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reply_row.add_child(reply_label)
	_plus = _button("+", Vector2(34, 34))
	_plus.name = "Plus"
	_plus.pressed.connect(_change.bind(1))
	reply_row.add_child(_plus)
	_send = _button("Send", Vector2(90, 34))
	_send.name = "Send"
	_send.pressed.connect(_send_pressed)
	reply_row.add_child(_send)
	_status = _label("", &"DimLabel", 400)
	outer.add_child(_status)
	await get_tree().process_frame
	_place()

func _go(step: int) -> void:
	shown = clampi(shown + step, 0, ship.letters.size() - 1)
	_refresh()

func _change(step: int) -> void:
	if _is_current() and ship.can_reply():
		ship.set_reply(ship.reply + step)
		_refresh()

# Send: the reply is saved, the panel closes at once and the game goes on. It cannot be changed any more.
func _send_pressed() -> void:
	if _is_current() and ship.send_reply():
		close()

func _is_current() -> bool:
	return shown == ship.letters.size() - 1

func _process(_delta: float) -> void:
	if is_open:
		_refresh()
		_place()

func _refresh() -> void:
	if not is_open or not is_instance_valid(_root) or shown < 0 or shown >= ship.letters.size():
		return
	var l: Dictionary = ship.letters[shown]
	_count.text = "Letter %d of %d" % [shown + 1, ship.letters.size()]
	_prev.disabled = shown <= 0
	_next.disabled = shown >= ship.letters.size() - 1
	_sender.text = "From %s, Day %d" % [l["sender"], int(l["day"])]
	_body.text = String(l["body"])
	var offer: int = int(l["offer"])
	_offer.text = "They can send %d on the next ship: %s." % [offer, SettlerData.people_text(l["people"])]
	var editable: bool = _is_current() and ship.can_reply()
	var reply_value: int = ship.reply if _is_current() else int(l["reply"])
	var reply_label: Label = _root.find_child("ReplyCount", true, false)
	if reply_label != null:
		if _is_current() and ship.reply_is_sent:
			reply_label.text = "Reply sent: %d" % ship.reply
		elif editable:
			reply_label.text = "Reply: %d" % reply_value
		elif int(l["reply"]) >= 0:
			reply_label.text = "Reply sent: %d" % int(l["reply"]) if bool(l["sent"]) else "No reply was sent"
		else:
			reply_label.text = "Reply: -"
	_minus.disabled = not editable or ship.reply <= 0
	_plus.disabled = not editable or ship.reply >= offer
	_send.disabled = not editable
	if editable:
		_status.text = "Write how many you will take. The reply sails with the ship, so it decides who is on the ship after this one."
	elif _is_current() and ship.reply_is_sent:
		_status.text = "Reply sent: %d. It goes home with the ship." % ship.reply
	elif _is_current() and ship.state != ShipManager.State.DOCKED:
		_status.text = "The ship has sailed." if bool(l["sent"]) == false and int(l["reply"]) == 0 else "Reply sent: %d" % int(l["reply"])
	else:
		_status.text = "An old letter."

func _place() -> void:
	if not is_instance_valid(_panel):
		return
	# the letter's own text gives up height first (down to a few lines)
	var frame: float = _panel.get_theme_stylebox("panel").get_minimum_size().y
	var above: float = _panel.get_combined_minimum_size().y - frame - _scroll.get_combined_minimum_size().y
	var others: float = _content.get_combined_minimum_size().y - _text_scroll.custom_minimum_size.y
	var room: float = Ui.screen_size().y - Ui.PANEL_MARGIN * 2.0 - frame - above - others
	_text_scroll.custom_minimum_size.y = clampf(room, float(Ui.px(60)), float(Ui.px(215)))
	Ui.fit_scroll(_panel, _scroll, _content)
	_panel.reset_size()
	var size: Vector2 = _panel.get_combined_minimum_size()
	_panel.size = size
	var screen: Vector2 = Ui.screen_size()
	_panel.position = Vector2(roundf((screen.x - size.x) * 0.5), roundf((screen.y - size.y) * 0.5))
