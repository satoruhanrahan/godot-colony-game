extends Control

# The main scene's frame. The WORLD runs in a SubViewport of exactly 480 x 270 (the same pixels as before: art, camera,
# pixel snapping, nearest filtering all untouched) that is shown enlarged by the biggest WHOLE number that fits the
# window, in the middle of it (black bars round it). Everything you read is NOT in there: the UI (the Ui autoload) is
# drawn on top at the real window resolution, so text and UI art are crisp at any window size.
#
# Mouse and key events reach the world through the SubViewportContainer (positions are converted back to the 480 x 270
# view). The world's sounds are positional in that viewport (AudioManager.set_host).
#
# A NEW GAME starts on the WATER (voyage.gd): the world is first made as a PREVIEW of the island (GameStart.intro_preview) and the player sails the ship round it, drops anchor, rows the rowboat to a
# shore and gets off; then the screen fades out, the real world is made again (the same island, the settlement at the shore he chose, his ship at anchor and the rowboat on the beach) and the screen
# fades in; the game clock and the ship schedule start there. BB_FIXED_START=1 (the bug-bash, the tests) skips the voyage: the world starts at the old fixed spot, as it always did.

const BASE: Vector2i = Vector2i(480, 270)

@export var world_scene: PackedScene = preload("res://scenes/lumberjack_test.tscn")

var container: SubViewportContainer
var world_viewport: SubViewport
var world: Node
# The black fade between the choice and the game.
var _fade: Node = null
var _switching: bool = false
# The whole-number enlargement of the world now.
var factor: int = 2

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# black bars round the world (the world's own background is untouched)
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.03, 0.025, 0.02)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	container = SubViewportContainer.new()
	container.name = "WorldContainer"
	container.stretch = true
	container.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	container.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(container)
	world_viewport = SubViewport.new()
	world_viewport.name = "WorldViewport"
	world_viewport.size = BASE
	world_viewport.audio_listener_enable_2d = true
	world_viewport.handle_input_locally = true
	container.add_child(world_viewport)
	Ui.shell = self
	AudioManager.set_host(world_viewport)
	_fade = load("res://scripts/screen_fade.gd").new()
	add_child(_fade)
	if Voyage.wanted():
		_start_intro()
	else:
		world = world_scene.instantiate()
		world_viewport.add_child(world)
	get_tree().root.size_changed.connect(_layout)
	_layout()

# A loaded game's world takes the place of the one that was running (SaveSystem.replace_world).
func set_world(new_world: Node) -> void:
	if _continue != null:
		_continue.queue_free()
		_continue = null
	_switching = false
	world = new_world
	world_viewport.add_child(world)
	if world.intro_preview:
		var voyage := Voyage.new()
		world.add_child(voyage)
		voyage.landed.connect(_on_landed)

# The start screen's "Continue" (the newest save) and "Load game", while the player has not yet begun to choose.
var _continue: Node = null

func _offer_continue() -> void:
	if SaveFiles.newest() == "":
		return
	_continue = load("res://scripts/continue_panel.gd").new()
	add_child(_continue)

# The island seed the search starts from: ISLAND_SEED when it is set (a repeatable game), else a new one each game. GameStart goes on from it until the island holds the guard rails.
func _first_seed() -> int:
	var env: String = OS.get_environment("ISLAND_SEED")
	if env.is_valid_int():
		return int(env)
	return randi_range(1, 99999)

func _start_intro() -> void:
	world = world_scene.instantiate()
	world.intro_preview = true
	world.island_seed = _first_seed()
	world_viewport.add_child(world)
	var voyage := Voyage.new()
	world.add_child(voyage)
	voyage.landed.connect(_on_landed)
	_offer_continue()

# The player got off at a shore ({} = the old fixed start): fade out, the real world at the site, fade in. `state`: where the ship and the rowboat lie and where he stands (Voyage.get_off).
func _on_landed(site: Dictionary, state: Dictionary = {}) -> void:
	if _switching:
		return
	_switching = true
	await _fade.fade_out(0.7)
	var seed_value: int = int(world.island_seed)
	var trees: Array = world.intro_trees
	world.queue_free()
	world = null
	await get_tree().process_frame
	await get_tree().process_frame
	world = world_scene.instantiate()
	if not site.is_empty():
		world.island_seed = seed_value
		world.landing_site = site
		world.vessel_state = state
		world.tree_points_override = trees
	world_viewport.add_child(world)
	_switching = false
	await _fade.fade_in(0.7)

func _exit_tree() -> void:
	if Ui.shell == self:
		Ui.shell = null
	AudioManager.set_host(AudioManager)

# The enlargement and the position of the world in the window.
func _layout() -> void:
	var window: Vector2 = Vector2(get_tree().root.size)
	factor = maxi(1, mini(int(window.x) / BASE.x, int(window.y) / BASE.y))
	container.stretch_shrink = factor
	container.size = Vector2(BASE * factor)
	container.position = ((window - container.size) * 0.5).floor()

# A point of the world's 480 x 270 view as a point of the window.
func viewport_to_screen(p: Vector2) -> Vector2:
	return container.position + p * float(factor)

# A point of the window as a point of the world's view.
func screen_to_viewport(p: Vector2) -> Vector2:
	return (p - container.position) / float(factor)
