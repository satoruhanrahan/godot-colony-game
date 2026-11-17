extends Node

# THE SHIP ON THE HUD: a line under the clock ("Ship in 3 days", "Ship docked, reply before it sails") and a 'Letters' button that reopens the current letter and the last
# five; and the owner of the letter panel, which it opens by itself when the ship docks (with the chime, played by the ShipManager) as soon as the player is awake.

var ship: Node = null
var panel: LetterPanel = null
var _hint: Label = null
var _button: Button = null
var _list_button: Button = null

func _ready() -> void:
	add_to_group("ship_hud")
	process_mode = Node.PROCESS_MODE_ALWAYS
	ship = get_parent().ship
	panel = LetterPanel.new()
	panel.name = "LetterPanel"
	add_child(panel)
	panel.setup(ship)
	_hint = Ui.screen_label("small")
	_button = Button.new()
	_button.text = "Letters"
	# (res://sprites/letter.png: the envelope, cropped to what is drawn)
	if ResourceLoader.exists("res://sprites/letter.png"):
		var tex: Texture2D = load("res://sprites/letter.png")
		var used: Rect2i = tex.get_image().get_used_rect()
		var envelope := AtlasTexture.new()
		envelope.atlas = tex
		envelope.region = Rect2(used)
		_button.icon = envelope
	_button.focus_mode = Control.FOCUS_NONE
	_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_button.add_theme_font_size_override("font_size", Ui.font_size("small"))
	_button.custom_minimum_size = Vector2(Ui.px(74), Ui.px(26))
	Ui.decorate_button(_button)
	_button.pressed.connect(_on_letters_pressed)
	Ui.menu_root.add_child(_button)
	_list_button = Button.new()
	_list_button.name = "ColonistsButton"
	_list_button.text = "Colonists"
	_list_button.focus_mode = Control.FOCUS_NONE
	_list_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_list_button.add_theme_font_size_override("font_size", Ui.font_size("small"))
	_list_button.custom_minimum_size = Vector2(Ui.px(90), Ui.px(26))
	Ui.decorate_button(_list_button)
	_list_button.pressed.connect(func() -> void: get_parent().colonist_list.toggle())
	Ui.menu_root.add_child(_list_button)

func _exit_tree() -> void:
	for n in [_hint, _button, _list_button]:
		if is_instance_valid(n):
			n.queue_free()

func _on_letters_pressed() -> void:
	if panel.is_open:
		panel.close()
	else:
		panel.open(-1)

func _process(_delta: float) -> void:
	if ship == null:
		return
	var hud: Node = get_tree().get_first_node_in_group("hud")
	var minimal: bool = hud != null and hud.is_minimal()
	_hint.visible = not minimal
	_button.visible = not minimal
	_list_button.visible = not minimal
	_hint.text = ship.hint_text()
	_hint.size = _hint.get_combined_minimum_size()
	# right-aligned under the clock's strip (art pixels: the strip is about 22 high from the top)
	var art: float = float(Ui.art_scale())
	var right: float = (Ui.art_size().x - 5.0 - Ui.top_right_reserve) * art
	var y: float = 24.0 * art
	_hint.position = Ui.snap(Vector2(right - _hint.size.x, y))
	_button.size = _button.get_combined_minimum_size()
	_button.position = Ui.snap(Vector2(right - _button.size.x, y + _hint.size.y + 3.0 * art))
	_list_button.size = _list_button.get_combined_minimum_size()
	_list_button.position = Ui.snap(Vector2(_button.position.x - _list_button.size.x - 4.0 * art, _button.position.y))
	var has_letter: bool = not ship.letters.is_empty()
	_button.disabled = not has_letter
	_button.text = "Letters" if not ship.letter_waiting else "Letters (new)"
	# The letter of a ship that docked comes up by itself once he is awake (not during the sleep skip, not over the pause menu).
	if ship.letter_waiting and not _player_asleep() and not Ui.is_paused():
		ship.letter_waiting = false
		panel.open(-1)

func _player_asleep() -> bool:
	var fast: Node = get_node_or_null("/root/FastForward")
	if fast != null and fast.locked:
		return true
	# (the fade and the time skip go on after he wakes, through the black and the fade back in: the letter waits for the end of it)
	var skip: Node = get_tree().get_first_node_in_group("sleep_skip")
	if skip != null and skip.is_active():
		return true
	var player: Node = get_tree().get_first_node_in_group("player")
	return player != null and (player.dead or player.state == player.State.SLEEPING or player.transitioning)
