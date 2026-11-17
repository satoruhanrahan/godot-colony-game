class_name ColonistPicker
extends Node2D

# SELECTING A COLONIST IS EASY (a child of the Colony, group "colonist_picker"):
#  - CURSOR HOVER FREEZE: a colonist who is idle, wandering or waiting for work (the one rule, Colonist.idle_blockers(all, hover = true): nothing in his hands, no job, task, errand, sleep, meal,
#    boarding, no Stay / Follow / Assist, not on the gangplank) stops and faces the cursor while it is over him or within ColonistHit.HOVER_MARGIN (16 px) of his body, and stays still until
#    the cursor has been away for hover_hold_seconds (1.5 s). It works wherever the player is.
#  - THE HIT BOX (ColonistHit): at least 24 x 32 px, the nearest colonist wins, the click's position is the one at the PRESS.
#  - A CLICK on a colonist selects him from anywhere (the colonist list opens with his orders; ColonistList.select stops him for 3 s, the current step finished first).
#  - THE REPORT: once a second while the cursor is on a colonist the console says his state and which condition prevented the stop (Colonist.idle_conditions_text).

@export var hover_report: bool = true

# For the self-check and the bug-bash: a world point to use instead of the mouse (null = the real mouse).
var override_world: Variant = null
var hovered: Node = null
var report_lines: int = 0
var last_report: String = ""
var _report_t: float = 0.0

func _ready() -> void:
	add_to_group("colonist_picker")

# Where the cursor is in the world, or Vector2.INF when it is not over the game (over a HUD button or panel, outside the world's window, a mode that owns the mouse).
func cursor_world() -> Vector2:
	if override_world != null:
		return override_world
	var tree: SceneTree = get_tree()
	if tree.paused or PanelClickOutside.modes_active(tree):
		return Vector2.INF
	var screen: Vector2 = Ui.get_viewport().get_mouse_position()
	if Ui.shell != null and not Ui.shell.container.get_global_rect().has_point(screen):
		return Vector2.INF
	if PanelClickOutside.hud_at(screen, []) != null:
		return Vector2.INF
	return get_global_mouse_position()

func _process(delta: float) -> void:
	hovered = null
	var world: Vector2 = cursor_world()
	if world == Vector2.INF:
		_report_t = 0.0
		return
	var c: Node = ColonistHit.at_world(get_tree(), world, ColonistHit.HOVER_MARGIN)
	if c == null:
		_report_t = 0.0
		return
	hovered = c
	c.cursor_over(world)
	_report_t -= delta
	if _report_t <= 0.0:
		_report_t = 1.0
		var player: Node2D = get_tree().get_first_node_in_group("player")
		last_report = "[hover] " + c.idle_conditions_text(player, true)
		report_lines += 1
		if hover_report and OS.is_debug_build():
			print(last_report)

# A press at this world point: the colonist under it (the generous box, the nearest) is selected, whatever his distance. Returns him, or null when the press was not for a colonist
# (nobody there, or an item lying nearer the point). A colonist who cannot be talked to says why.
func select_at(world: Vector2, player: Node = null) -> Node:
	var c: Node = ColonistHit.at_world(get_tree(), world)
	if c == null or ColonistHit.pickup_nearer(get_tree(), world, c):
		return null
	var why: String = c.talk_block_reason()
	if why != "":
		if player != null and player.get("interaction") != null:
			player.interaction.show_message(why)
		return c
	var colony: Node = get_tree().get_first_node_in_group("colony")
	if colony != null and colony.colonist_list != null:
		colony.colonist_list.open(c)
	else:
		c.orders_panel.open_for(player)
	return c
