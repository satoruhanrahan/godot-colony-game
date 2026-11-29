extends Node

# THE START SCREEN'S BUTTONS (made by the Shell when there is a save): "Continue" loads the newest save, "Load game" opens the load panel. They stand under the pause button while the player is
# still at the helm of the first voyage and go as soon as he drops the anchor.

var box: VBoxContainer = null
var continue_button: Button = null
var load_button: Button = null
var slot: String = ""

func _ready() -> void:
	name = "ContinuePanel"
	slot = SaveFiles.newest()
	var head: Dictionary = SaveFiles.describe(slot)["header"]
	box = VBoxContainer.new()
	box.name = "ContinueButtons"
	box.add_theme_constant_override("separation", Ui.px(6))
	Ui.menu_root.add_child(box)
	var day: int = int(head.get("day", 0))
	continue_button = _button("Continue: %s%s" % [head.get("name", ""), " (day %d)" % day if day > 0 else ""], _continue_game)
	load_button = _button("Load game", func() -> void: Ui.pause_menu.open_load_from_start())

func _button(text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(0, Ui.px(36))
	Ui.decorate_button(b)
	b.pressed.connect(action)
	box.add_child(b)
	return b

func _continue_game() -> void:
	var why: String = SaveSystem.load_slot(get_tree(), slot)
	if why != "":
		Ui.pause_menu.open_load_from_start()
		Ui.pause_menu.saves._status.text = why

func _process(_delta: float) -> void:
	var voyage: Node = Voyage.instance
	box.visible = voyage != null and is_instance_valid(voyage) and voyage.first_landing and voyage.mode == Voyage.Mode.SAILING
	box.reset_size()
	box.position = Ui.snap(Vector2(Ui.screen_size().x - box.size.x - float(Ui.px(8)), float(Ui.px(56))))

func _exit_tree() -> void:
	if is_instance_valid(box):
		box.queue_free()
