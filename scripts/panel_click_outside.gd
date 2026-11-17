class_name PanelClickOutside
extends Node

# THE ONE "CLICK OUTSIDE CLOSES IT" for the panels that sit over the game without pausing it (the colonist list with its Orders panel, the floating Orders panel, the Toolbox panel,
# the Forge panel). It lives under the Ui autoload (the main window, so it sees every click before the HUD and before the world), and for a left or right press OUTSIDE the panel:
#   - a COLONIST in the world: `on_colonist` is called (the colonist list selects him, the panel stays open and shows him); with no `on_colonist` he is just "outside";
#   - a HUD ELEMENT (the Letters or Colonists button, the build button, a tab ...): the panel closes and the click goes on to that element, which does its own thing;
#   - the WORLD: the panel closes and the click is eaten (it does not also chop, walk, pick up ...).
# Not "outside" at all (the click is left alone): while a designation mode, build mode, the rope / a carry, the pause menu or the Letters panel is up. A panel that pauses the game and must
# not close this way (the Letters panel) simply does not use this. Esc stays the Ui's (Ui.register_closable).
#
# Use:  PanelClickOutside.attach(self, Callable(self, "is_panel_open"), Callable(self, "screen_rects"), Callable(self, "close"), Callable(self, "on_colonist_clicked"))

var owner_name: String = ""
var is_open: Callable
# () -> Array of Rect2 (window pixels): every part of the panel (and a button that toggles it: that counts as inside, it handles its own click).
var rects: Callable
var close_panel: Callable
# (colonist) -> void, or invalid.
var on_colonist: Callable
# For the self-check and the bug-bash: how the last click was dealt with ("inside", "colonist", "hud", "world", "mode", "closed").
var last_result: String = ""
var closed_count: int = 0

static func attach(who: Node, open_check: Callable, rect_list: Callable, close_call: Callable, colonist_call: Callable = Callable()) -> PanelClickOutside:
	var h := PanelClickOutside.new()
	h.name = "ClickOutside_%s" % who.name
	h.owner_name = str(who.name)
	h.is_open = open_check
	h.rects = rect_list
	h.close_panel = close_call
	h.on_colonist = colonist_call
	Ui.add_child(h)
	who.tree_exiting.connect(h.queue_free)
	return h

# True while a mode owns the clicks (they are not "outside" clicks then).
static func modes_active(tree: SceneTree) -> bool:
	for n in tree.get_nodes_in_group("designation_mode"):
		if n.is_active():
			return true
	for n in tree.get_nodes_in_group("build_mode"):
		if n.active:
			return true
	for n in tree.get_nodes_in_group("carry_together"):
		if n.has_method("is_active") and n.is_active():
			return true
	var player: Node = tree.get_first_node_in_group("player")
	if player != null and player.has_method("is_dragging") and player.is_dragging():
		return true
	if Ui.pause_menu != null and Ui.pause_menu.paused:
		return true
	return false

# The world point under a point of the window (the world is shown enlarged in the middle of it when there is a shell; else the window is the world).
static func world_of_screen(tree: SceneTree, screen_pos: Vector2) -> Vector2:
	if Ui.shell != null and Ui.shell.world_viewport != null:
		return Ui.shell.world_viewport.get_canvas_transform().affine_inverse() * Ui.shell.screen_to_viewport(screen_pos)
	return tree.root.get_canvas_transform().affine_inverse() * screen_pos

# ...and back: where a world point is in the window.
static func screen_of_world(tree: SceneTree, world_pos: Vector2) -> Vector2:
	if Ui.shell != null and Ui.shell.world_viewport != null:
		return Ui.shell.viewport_to_screen(Ui.shell.world_viewport.get_canvas_transform() * world_pos)
	return tree.root.get_canvas_transform() * world_pos

# The colonist under a point of the window, or null.
static func colonist_at_screen(tree: SceneTree, screen_pos: Vector2) -> Node:
	if Ui.shell != null and not Ui.shell.container.get_global_rect().has_point(screen_pos):
		return null
	# (the one hit box of a colonist: at least 24 x 32 px, the nearest wins: colonist_hit.gd)
	return ColonistHit.at_world(tree, world_of_screen(tree, screen_pos))

# A HUD element under the point: a visible button, or anything that stops the mouse, in the Ui layers (not a full-screen catcher), other than the panel itself.
static func hud_at(screen_pos: Vector2, skip: Array) -> Control:
	var best: Control = null
	for root in [Ui.menu_root, Ui.over_root, Ui.text_root]:
		if root != null:
			best = _search(root, screen_pos, skip, best)
	return best

static func _search(node: Node, pos: Vector2, skip: Array, best: Control) -> Control:
	if node is CanvasItem and not node.visible:
		return best
	for s in skip:
		if is_instance_valid(s) and s == node:
			return best
	if node is Control:
		var c: Control = node
		var screen: Vector2 = Ui.screen_size()
		var full_screen: bool = c.size.x >= screen.x * 0.95 and c.size.y >= screen.y * 0.95
		if not full_screen and c.mouse_filter != Control.MOUSE_FILTER_IGNORE and (c is BaseButton or c.mouse_filter == Control.MOUSE_FILTER_STOP) and c.get_global_rect().has_point(pos):
			best = c
	for child in node.get_children():
		best = _search(child, pos, skip, best)
	return best

func _input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed and (event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT)):
		return
	handle_press(event.position, event.button_index == MOUSE_BUTTON_LEFT, event)

# One press at a window point (public: the self-check and the bug-bash drive it with the real events). Returns what happened.
func handle_press(pos: Vector2, left: bool = true, event: InputEvent = null) -> String:
	if not is_open.is_valid() or not is_open.call():
		last_result = "closed"
		return last_result
	if modes_active(get_tree()):
		last_result = "mode"
		return last_result
	var parts: Array = rects.call() if rects.is_valid() else []
	for r in parts:
		if Rect2(r).has_point(pos):
			last_result = "inside"
			return last_result
	if left and on_colonist.is_valid():
		var c: Node = colonist_at_screen(get_tree(), pos)
		if c != null:
			on_colonist.call(c)
			last_result = "colonist"
			if event != null:
				get_viewport().set_input_as_handled()
			return last_result
	var hud: Control = hud_at(pos, [])
	close_panel.call()
	closed_count += 1
	if hud != null:
		# (the HUD element gets the click and does its own action: the panel only closes)
		last_result = "hud"
		return last_result
	if event != null:
		get_viewport().set_input_as_handled()
	last_result = "world"
	return last_result
