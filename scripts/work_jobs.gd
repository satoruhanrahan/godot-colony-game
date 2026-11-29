extends RefCounted

# THE WORK JOBS OF A COLONIST: what the roles (Lumberjack, Sawyer, Hauler, Builder) and the designated tasks (chop these trees,
# saw logs, haul a zone, build these) actually DO. Every job is a JobBoard.Job (job_board.gd): the colonist's order AI
# (colonist_order_ai.gd) asks the board for one (JobBoard.pick_for -> WorkJobs.pick), runs execute() every frame until it returns
# true, and calls release() whenever the job ends or is interrupted, so a claim can never be left behind.
#
#   pick(): the order the precedence list gives (colonist_orders.gd): something already in his hands first, then the designated TASKS
#   in the order they were given (nearest target first inside a task), then the ROLES in his priority order.
#
# The jobs use the same objects and rules as the player and the NPC workers (Logistics for where things go; WorkActions for the
# hits; tree.claim_log, storage.add_log, pit_saw.accept_log, pile.reserve, building.planks_reserved ...), at friend_work_efficiency of
# the player's own work time, with the same energy and hunger scaling.
#
# Failures never loop: a job that cannot go on says why ONCE (ColonistOrderAI.fail), skips that target for SKIP_SECONDS and lets
# the next one be tried.

const Logistics = preload("res://scripts/logistics.gd")
const WorkActions = preload("res://scripts/work_actions.gd")
const JobBoardScript = preload("res://scripts/job_board.gd")
const PlankPiles = preload("res://scripts/plank_piles.gd")
const Items = preload("res://scripts/items.gd")

const DRAG_MULT: float = 0.5
const PLANK_MULT: float = 0.75
const SKIP_SECONDS: float = 30.0
const ROLE_RADIUS_PX: float = 240.0
const STACK_RADIUS_PX: float = 90.0

# --- The base of every job ---------------------------------------------------------------------------------------------------

class WorkJob extends JobBoardScript.Job:
	var c = null
	var ai = null
	var task: Dictionary = {}
	var role: StringName = &""
	var phase: String = ""
	var failed: bool = false
	var is_return: bool = false
	# The order AI checks once, when the job starts, that he holds no tool that is not the job's own (primary_tool), and sends it back first.
	var start_checked: bool = false
	var _timer: float = 0.0
	var _stuck_base: int = 0
	var unreachable: bool = false

	func setup(colonist, task_dict: Dictionary, role_name: StringName) -> void:
		c = colonist
		ai = colonist.order_ai
		task = task_dict
		role = role_name
		type = StringName(role_name if role_name != &"" else task_dict.get("type", &""))

	func can_do(_colonist) -> bool:
		return true

	# The tool this job works with when it starts (&"" for none): a tool he holds that is not this one goes back to the toolbox before the job begins.
	func primary_tool() -> StringName:
		return &""

	func claim(colonist) -> bool:
		claimed_by = colonist
		return true

	func describe() -> String:
		return "Working"

	# "(3 marked left)" and the like, for the status line.
	func suffix() -> String:
		return ""

	func player() -> Node:
		return c.get_tree().get_first_node_in_group("player")

	# One step towards `point`, slower while dragging a log or carrying a plank. True once he is there; `unreachable` is set when he
	# has been stuck on the way three times.
	func walk(point: Vector2, delta: float, mult: float = 1.0) -> bool:
		var load_mult: float = 1.0
		if ai.dragger.is_dragging():
			load_mult = DRAG_MULT
		elif not ai.carrying.is_empty():
			load_mult = PLANK_MULT
		var arrived: bool = ai.go(point, delta, mult * load_mult)
		if ai.stuck_events - _stuck_base >= 3:
			unreachable = true
		if ai.dragger.is_dragging():
			ai.dragger.update()
		return arrived

	func new_target() -> void:
		_stuck_base = ai.stuck_events
		unreachable = false
		ai.waypoints_reset()

	# True when a strike is due (he stands working; the time between strikes is the player's own, scaled).
	func swing(delta: float, kind: StringName) -> bool:
		ai.working = true
		# a tool at 0 % cannot be used for its action ("The axe is worn out": said once, and it goes back to the box)
		if not ai.tools.can_use(kind):
			return false
		# the player's work animation runs for the whole action (stretched to its time) and the hit comes at its strike frame
		if not c.animator.work_cycle(kind, delta, interval(kind), c.carry_state()):
			return false
		ai.strikes += 1
		if WorkActions.tool_of(kind) != &"":
			ai.tools.touch()
		# ONE ACTION TICK of wear for the tool in his hands (tool_wear.gd: the axe on a chop, the hoe on a till, the bucket on a scoop ...)
		ai.tools.wear(kind)
		return true

	func interval(kind: StringName) -> float:
		# (a settler whose background is this role works 1.15 times as fast: Colonist.role_multiplier)
		return WorkActions.seconds(kind, player()) / maxf(0.1, c.rest.efficiency() * c.colony.friend_work_efficiency * c.role_multiplier(role))

	# The tool this kind of work needs (ToolConfig.job_tools) fetched and in his hands: 1 = he holds it, 0 = on his way for it, -1 = it cannot be
	# had (said), -2 = another tool is in his hands and goes back first (the job ends quietly and is picked again).
	func ensure_tool(kind: StringName, delta: float) -> int:
		return ai.tools.ensure(self, WorkActions.tool_of(kind), delta)

	# The job ends as a failure on this target (the reason has been said).
	# (the target is left alone for SKIP_SECONDS: with no usable tool for it - every one worn - the pick must not start the same job again and again)
	func abort(_node = null) -> bool:
		if _node != null and is_instance_valid(_node):
			ai.skip(_node, SKIP_SECONDS)
		failed = true
		return true

	func face(at: Vector2) -> void:
		c.flip_h = at.x < c.position.x

	# The job cannot go on: say why (once), skip the target for a while, and end.
	func give_up(key: String, text: String, node = null) -> bool:
		ai.fail(key, text)
		if node != null:
			ai.skip(node, SKIP_SECONDS)
		failed = true
		return true

	func give_up_unreachable(node, what: String) -> bool:
		return give_up("unreachable_" + what, "Cannot reach the %s." % what, node)

# --- Chop / delimb / drag a log ------------------------------------------------------------------------------------------------

class ChopJob extends WorkJob:
	var tree_node: Node2D = null
	var deliver: bool = true
	var prefer_storage: bool = false
	var dest: Dictionary = {}
	var trunk: Node2D = null
	var _log_claimed: bool = false
	var _attached: bool = false
	var _claimed: bool = false
	var _spot: Vector2 = Vector2.INF
	var _arrived: bool = false
	var _pickup: Vector2 = Vector2.ZERO

	func init_tree(t: Node2D, deliver_logs: bool, prefer_store: bool = false) -> ChopJob:
		tree_node = t
		deliver = deliver_logs
		prefer_storage = prefer_store
		target = t
		return self

	func claim(colonist) -> bool:
		if tree_node == null or not is_instance_valid(tree_node):
			return false
		if tree_node.is_standing() or tree_node.is_felled():
			if not tree_node.try_claim(colonist):
				return false
			_claimed = true
			phase = "fell" if tree_node.is_standing() else "delimb"
		elif tree_node.is_delimbed() and deliver:
			if tree_node.logs_ready <= 0 or tree_node.log_claimed_by != null:
				return false
			phase = "take"
		else:
			return false
		claimed_by = colonist
		new_target()
		return true

	func describe() -> String:
		var text: String = "Chopping a tree"
		match phase:
			"delimb":
				text = "Delimbing a tree"
			"take":
				text = "Putting the %s away" % String(ai.tools.held).replace("_", " ") if ai.tools.holding() else "Going for a log"
			"deliver":
				text = "Hauling a log"
		return text + suffix()

	func suffix() -> String:
		if task.get("type", &"") == &"chop":
			var left: int = task["trees"].size()
			return " (%d marked left)" % left
		return ""

	# The kind of work of the phase: felling is "chop" (the axe, the chop animation's time, the chop sound), trimming "delimb".
	func _kind() -> StringName:
		return &"chop" if phase == "fell" else &"delimb"

	func primary_tool() -> StringName:
		return WorkActions.tool_of(_kind()) if phase == "fell" or phase == "delimb" else &""

	func _spot_for(kind: StringName) -> Vector2:
		var pl: Node = player()
		var side: float = 1.0 if c.position.x > tree_node.position.x else -1.0
		var offs: Vector2 = pl.fell_stand_offset if kind == &"chop" else pl.delimb_stand_offset
		return Vector2(tree_node.position.x - side * offs.x, tree_node.position.y + offs.y).round()

	func execute(colonist, delta: float) -> bool:
		if tree_node == null or not is_instance_valid(tree_node):
			return true
		match phase:
			"fell", "delimb":
				if phase == "fell" and not tree_node.is_standing():
					phase = "delimb"
					_spot = Vector2.INF
					_arrived = false
				if phase == "delimb" and not tree_node.is_felled():
					return _after_delimb()
				var tk: int = ensure_tool(_kind(), delta)
				if tk == 0:
					return false
				if tk == -2:
					return true
				if tk < 0:
					return abort(tree_node)
				if _spot == Vector2.INF:
					_spot = _spot_for(_kind())
					new_target()
					_arrived = false
				if not _arrived:
					if walk(_spot, delta):
						_arrived = true
						face(tree_node.global_position)
						_timer = interval(_kind())
					elif unreachable:
						return give_up_unreachable(tree_node, "tree")
					return false
				face(tree_node.global_position)
				if swing(delta, _kind()):
					var r: Dictionary = WorkActions.chop(c.get_tree(), tree_node, _kind(), player().hits_per_chop)
					if r["finished"]:
						if phase == "fell":
							phase = "delimb"
							_spot = Vector2.INF
							_arrived = false
						else:
							return _after_delimb()
				return false
			"take":
				return _take(delta)
			"deliver":
				return _deliver(delta)
		return true

	func _after_delimb() -> bool:
		if _claimed:
			tree_node.release_claim(c)
			_claimed = false
		if not deliver:
			_finish_tree()
			return true
		phase = "take"
		new_target()
		return false

	func _finish_tree() -> void:
		if task.get("type", &"") == &"chop":
			load("res://scripts/designation_mode.gd").clear_for(c.get_tree(), tree_node)
			task["trees"].erase(tree_node)
			task["done"] = int(task.get("done", 0)) + 1

	func _take(delta: float) -> bool:
		if tree_node.logs_ready <= 0 and not _log_claimed:
			return true
		dest = Logistics.log_destination(c.get_tree(), c.position, prefer_storage)
		if dest.is_empty() and not _log_claimed:
			return give_up("nowhere", "Nowhere to store it.", tree_node)
		# A log needs both hands: the tool is set down first (he picks it up again for the next tree).
		if not _attached and ai.free_hands(self, delta) != 1:
			return false
		if not _log_claimed:
			trunk = tree_node.claim_log(c)
			if trunk == null:
				return true
			_log_claimed = true
			_pickup = ai.dragger.pickup_point(trunk)
			new_target()
		if walk(_pickup, delta):
			ai.dragger.attach(trunk)
			_attached = true
			ai.drag_tree = tree_node
			c.flip_h = ai.dragger.pickup_away < 0.0
			phase = "deliver"
			new_target()
		elif unreachable:
			return give_up_unreachable(tree_node, "log")
		return false

	func _deliver(delta: float) -> bool:
		if dest.is_empty() or not is_instance_valid(dest["node"]):
			dest = Logistics.log_destination(c.get_tree(), c.position, prefer_storage)
			if dest.is_empty():
				release()
				return give_up("nowhere", "Nowhere to store it.", tree_node)
			new_target()
		if walk(dest["stop"], delta):
			if Logistics.accept_log(dest):
				ai.dragger.release()
				tree_node.finish_log()
				ai.drag_tree = null
				_attached = false
				_log_claimed = false
				_finish_tree()
				return true
			dest = {}
		elif unreachable:
			release()
			return give_up_unreachable(tree_node, "storage")
		return false

	func release() -> void:
		if tree_node != null and is_instance_valid(tree_node):
			if _attached:
				var t: Node2D = ai.dragger.drop()
				tree_node.return_log(t)
				ai.drag_tree = null
			elif _log_claimed and trunk != null and is_instance_valid(trunk):
				tree_node.return_log(trunk)
			if _claimed:
				tree_node.release_claim(c)
		_attached = false
		_log_claimed = false
		_claimed = false
		super.release()

# --- Saw logs at the pit saw (alone) --------------------------------------------------------------------------------------------

class SawJob extends WorkJob:
	var pit: Node2D = null
	var tree_node: Node2D = null
	var store: Node2D = null
	var trunk: Node2D = null
	var _attached: bool = false
	var _have_log: bool = false
	var _pickup: Vector2 = Vector2.ZERO

	func init_pit(p: Node2D) -> SawJob:
		pit = p
		target = p
		return self

	# Gets hold of a log (a loose one, else one out of Storage), or finds the pit already loaded.
	func claim(colonist) -> bool:
		if pit == null or not is_instance_valid(pit) or not pit.is_built():
			return false
		claimed_by = colonist
		if pit.state == pit.State.LOADED and pit.worker == null:
			phase = "wait"
			new_target()
			return true
		if pit.state != pit.State.EMPTY:
			# someone else is using it (the player, or two others at work): he does something else and says so once
			claimed_by = null
			if pit.state == pit.State.SAWING or pit.state == pit.State.WAITING_FOR_WORKERS:
				ai.fail("pitbusy", "The pit saw is in use.")
			return false
		var loose: Array = Logistics.loose_logs(c.get_tree())
		var t: Node2D = Logistics.nearest(loose, c.position)
		if t != null:
			trunk = t.claim_log(colonist)
			if trunk != null:
				tree_node = t
				_have_log = true
				_pickup = ai.dragger.pickup_point(trunk)
				phase = "fetch"
				new_target()
				return true
		var s: Node2D = Logistics.nearest(c.get_tree().get_nodes_in_group("storages").filter(func(st) -> bool: return st.logs_stored > 0), c.position)
		if s != null and s.take_log():
			store = s
			trunk = Logistics.spawn_storage_log(s, c.get_parent())
			_have_log = true
			_pickup = ai.dragger.pickup_point(trunk)
			phase = "fetch"
			new_target()
			return true
		claimed_by = null
		ai.fail("nologs", "No logs to saw.")
		return false

	func describe() -> String:
		match phase:
			"fetch":
				return "Going for a log"
			"carry":
				return "Taking a log to the pit saw"
			"wait":
				return "Waiting for you at the saw pit"
		return "Sawing"

	func execute(colonist, delta: float) -> bool:
		if pit == null or not is_instance_valid(pit):
			return true
		match phase:
			"fetch":
				if ai.free_hands(self, delta) != 1:
					return false
				if walk(_pickup, delta):
					ai.dragger.attach(trunk)
					_attached = true
					ai.drag_tree = tree_node
					c.flip_h = ai.dragger.pickup_away < 0.0
					phase = "carry"
					new_target()
				elif unreachable:
					return give_up_unreachable(tree_node if tree_node != null else pit, "log")
				return false
			"carry":
				if walk(pit.interact_point().round(), delta):
					if pit.accept_log():
						ai.dragger.release()
						if tree_node != null and is_instance_valid(tree_node):
							tree_node.finish_log()
						ai.drag_tree = null
						_attached = false
						_have_log = false
						phase = "wait"
						new_target()
					else:
						release()
						return give_up("pitbusy", "The pit saw is in use.", pit)
				elif unreachable:
					release()
					return give_up_unreachable(pit, "pit saw")
				return false
			"wait":
				# The pit saw is a two-person tool: he does not saw by himself. He stands at his end of it and waits until the player presses E at it (then the pit
				# takes him as the other operator, and he is let go again when it stops).
				if pit.state != pit.State.LOADED:
					return true
				if walk(pit.colonist_spot_world().round(), delta):
					ai.working = false
					ai.fail("sawwait", "Waiting for you at the saw pit")
					c.flip_h = pit.global_position.x < c.position.x
					ai._stand()
				elif unreachable:
					return give_up_unreachable(pit, "pit saw")
				return false
		return true

	func release() -> void:
		if _attached:
			var t: Node2D = ai.dragger.drop()
			if tree_node != null and is_instance_valid(tree_node):
				tree_node.return_log(t)
			elif store != null and is_instance_valid(store):
				store.add_log()
				t.queue_free()
			ai.drag_tree = null
		elif _have_log and trunk != null and is_instance_valid(trunk):
			if tree_node != null and is_instance_valid(tree_node):
				tree_node.return_log(trunk)
			elif store != null and is_instance_valid(store):
				store.add_log()
				trunk.queue_free()
		_attached = false
		_have_log = false
		super.release()

# --- Carry a plank to Storage ---------------------------------------------------------------------------------------------------

class HaulPlankJob extends WorkJob:
	var pile: Node2D = null
	var dest: Dictionary = {}
	var _reserved: bool = false

	func init_pile(p: Node2D) -> HaulPlankJob:
		pile = p
		target = p
		return self

	func claim(colonist) -> bool:
		if pile == null or not is_instance_valid(pile) or not pile.reserve():
			return false
		dest = Logistics.plank_destination(c.get_tree(), c.position)
		if dest.is_empty():
			pile.reserved = maxi(0, pile.reserved - 1)
			ai.fail("nowhere", "Nowhere to store it.")
			ai.skip(pile, SKIP_SECONDS)
			return false
		_reserved = true
		claimed_by = colonist
		phase = "to_pile"
		new_target()
		return true

	func describe() -> String:
		return "Fetching a plank" if phase == "to_pile" else "Carrying a plank"

	func execute(colonist, delta: float) -> bool:
		match phase:
			"to_pile":
				if pile == null or not is_instance_valid(pile):
					_reserved = false
					return true
				if ai.free_hands(self, delta) != 1:
					return false
				if walk(pile.interact_point().round(), delta):
					pile.take_reserved()
					_reserved = false
					ai.set_carry(&"plank", 1)
					phase = "to_dest"
					new_target()
				elif unreachable:
					return give_up_unreachable(pile, "planks")
				return false
			"to_dest":
				if dest.is_empty() or not is_instance_valid(dest["node"]) or dest["node"].plank_room() <= 0:
					dest = Logistics.plank_destination(c.get_tree(), c.position)
					new_target()
					if dest.is_empty():
						ai.drop_carry()
						return give_up("nowhere", "Nowhere to store it.")
				if walk(dest["stop"], delta):
					if dest["node"].add_planks(1) > 0:
						AudioManager.play("plank_drop", c.position)
						ai.clear_carry()
						return true
					dest = {}
				elif unreachable:
					return give_up_unreachable(dest["node"], "storage")
				return false
		return true

	func release() -> void:
		if _reserved and pile != null and is_instance_valid(pile):
			pile.reserved = maxi(0, pile.reserved - 1)
		_reserved = false
		super.release()

# --- Carry a loose item to a crate ----------------------------------------------------------------------------------------------

class HaulItemJob extends WorkJob:
	var item: Node2D = null
	var dest: Dictionary = {}
	var _kind: StringName = &""

	func init_item(i: Node2D) -> HaulItemJob:
		item = i
		target = i
		return self

	func claim(colonist) -> bool:
		if item == null or not is_instance_valid(item) or (item.get_meta(&"claimed_by") if item.has_meta(&"claimed_by") else null) != null:
			return false
		dest = Logistics.item_destination(c.get_tree(), item.kind, c.position)
		if dest.is_empty():
			ai.fail("nowhere", "Nowhere to store it.")
			ai.skip(item, SKIP_SECONDS)
			return false
		item.set_meta(&"claimed_by", colonist)
		claimed_by = colonist
		phase = "to_item"
		new_target()
		return true

	func describe() -> String:
		return "Fetching %s" % Items.name_of(item.kind).to_lower() if phase == "to_item" and is_instance_valid(item) else "Carrying it to a crate"

	func execute(colonist, delta: float) -> bool:
		match phase:
			"to_item":
				if item == null or not is_instance_valid(item):
					return true
				if ai.free_hands(self, delta) != 1:
					return false
				if walk(item.interact_point().round(), delta):
					_kind = item.kind
					ai.set_carry(_kind, item.amount())
					item.remove_from_group("ground_items")
					item.queue_free()
					phase = "to_door"
					new_target()
				elif unreachable:
					return give_up_unreachable(item, "item")
				return false
			"to_door":
				if dest.is_empty() or not is_instance_valid(dest["node"]) or dest["node"].is_full():
					dest = Logistics.item_destination(c.get_tree(), _kind, c.position)
					new_target()
					if dest.is_empty():
						ai.drop_carry()
						return give_up("nowhere", "Nowhere to store it.")
				if walk(dest["door"].round(), delta):
					# (into a building he goes, out of sight; at a crate in the open he stands by it and lifts the lid)
					if dest.get("outdoor", false):
						dest["node"].open_lid()
						_timer = 0.4
					else:
						c.set_body_visible(&"job", false)
						_timer = 0.7
					phase = "inside"
				elif unreachable:
					return give_up_unreachable(dest["node"], "crate")
				return false
			"inside":
				_timer -= delta
				if _timer > 0.0:
					return false
				var crate: Node2D = dest["node"]
				var amount: int = int(ai.carrying.get("amount", 0))
				var ok: bool = crate.add_bag(amount) if _kind == &"seed_bag" else crate.add_item(_kind, 1) > 0
				_come_out()
				if ok:
					ai.clear_carry()
					return true
				ai.drop_carry()
				return give_up("nowhere", "Nowhere to store it.")
		return true

	func _come_out() -> void:
		if not c.visible and not c.in_room:
			c.set_body_visible(&"job", true)
			if dest.has("door"):
				c.position = dest["door"] + Vector2(0, 8)

	func release() -> void:
		if phase == "inside":
			_come_out()
		if item != null and is_instance_valid(item):
			item.set_meta(&"claimed_by", null)
		super.release()

# --- Build a blueprint: bring what it needs, then hammer ----------------------------------------------------------------------

class BuildJob extends WorkJob:
	var bp: Node2D = null
	var src: Dictionary = {}
	var _item: Node2D = null
	var _plank_reserved: bool = false
	var _hammer_claimed: bool = false
	var _need_kind: StringName = &""
	# A large stone he is fetching (claimed) / dragging to the blueprint; a saw blade reserved in a toolbox.
	var _stone: Node2D = null
	var _stone_pick: Vector2 = Vector2.INF
	var _stone_attached: bool = false
	# A LOG he is fetching / dragging to the blueprint (the pier lists logs): the tree it lies from (null for one taken out of Storage), the Storage, the log itself, where he ties on.
	var _log_tree: Node2D = null
	var _log_store: Node2D = null
	var _log_trunk: Node2D = null
	var _log_pick: Vector2 = Vector2.INF
	var _log_attached: bool = false
	var _box_reserved: Node2D = null
	var _spot: Vector2 = Vector2.INF
	var _arrived: bool = false
	# A blueprint in a room (a bed, a crate, a table planned inside a House or a Storage): the room, and the place on its floor beside the
	# blueprint where he stands to hand things over and hammer (reachable from the door, found when the job is taken).
	var _room: Node2D = null
	var _room_spot: Vector2 = Vector2.INF

	func init_blueprint(b: Node2D) -> BuildJob:
		bp = b
		target = b
		return self

	# For a blueprint in a room: its standing place. False (said once, the blueprint skipped for a while) when there is none he can reach.
	func _find_room_spot() -> bool:
		_room = Logistics.room_of(c.get_tree(), bp.global_position)
		if _room == null:
			return true
		_room_spot = _room.standing_spot(Logistics.cover_rect(c.get_tree(), bp), bp.hammer_spot_world().round())
		if _room_spot == Vector2.INF:
			ai.fail("unreachable_blueprint", "Cannot reach the blueprint.")
			ai.skip(bp, SKIP_SECONDS)
			_room = null
			return false
		return true

	func location():
		return _room.building if _room != null and is_instance_valid(_room) else null

	func claim(colonist) -> bool:
		if bp == null or not is_instance_valid(bp) or bp.is_finished():
			return false
		if not _find_room_spot():
			return false
		claimed_by = colonist
		phase = "decide"
		new_target()
		return true

	# Already holding something the blueprint wants other than a plank (a saw blade): deliver it.
	func claim_carried_item(colonist) -> bool:
		var kind: StringName = ai.carrying.get("kind", &"")
		if bp == null or not is_instance_valid(bp) or bp.material_missing(kind) <= 0:
			return false
		if not _find_room_spot():
			return false
		_need_kind = kind
		claimed_by = colonist
		phase = "deliver"
		new_target()
		return true

	# Already holding a plank (after an interruption): deliver it.
	func claim_carried(colonist) -> bool:
		if bp == null or not is_instance_valid(bp) or bp.planks_needed() <= 0:
			return false
		if not _find_room_spot():
			return false
		bp.planks_reserved += 1
		_plank_reserved = true
		claimed_by = colonist
		phase = "deliver"
		new_target()
		return true

	# The shovel while the blueprint still has to be dug, else the hammer.
	func primary_tool() -> StringName:
		if bp == null or not is_instance_valid(bp):
			return &""
		return WorkActions.tool_of(_dig_kind() if bp.needs_digging() else &"hammer")

	# What the digging of this blueprint is (the pit saw's hole: the shovel; the mine entrance: the pickaxe).
	func _dig_kind() -> StringName:
		return bp.dig_kind() if bp != null and is_instance_valid(bp) and bp.has_method("dig_kind") else &"dig"

	# "Building a wooden bed in the House": a blueprint in a room says where it is.
	func describe() -> String:
		var name_text: String = bp.display_name() if bp != null and is_instance_valid(bp) else "a blueprint"
		var where: String = ""
		if _room != null and is_instance_valid(_room) and is_instance_valid(_room.building):
			name_text = "a " + name_text.to_lower()
			where = " in the %s" % Logistics.host_name(_room.building)
		match phase:
			"dig":
				return "Digging %s%s%s" % [name_text, where, suffix()]
			"hammer":
				return "Hammering %s%s%s" % [name_text, where, suffix()]
			"fetch", "take":
				return "Fetching %s for %s%s%s" % [String(_need_kind).replace("_", " "), name_text, where, suffix()]
			"deliver":
				return "Bringing %s to %s%s%s" % [String(_need_kind).replace("_", " ") if _need_kind != &"" else "a plank", name_text, where, suffix()]
			"stone_take", "stone_deliver":
				return "Hauling a large stone%s" % suffix()
			"log_take", "log_deliver":
				return "Hauling a log to %s%s" % [name_text, suffix()]
		return "Building %s%s%s" % [name_text, where, suffix()]

	func suffix() -> String:
		if task.get("type", &"") == &"build":
			return " (%d left)" % task["blueprints"].size()
		return ""

	func execute(colonist, delta: float) -> bool:
		if bp == null or not is_instance_valid(bp) or bp.is_finished():
			_done()
			return true
		match phase:
			"decide":
				return _decide()
			"dig":
				return _dig(delta)
			"fetch":
				return _fetch(delta)
			"deliver":
				return _deliver(delta)
			"hammer":
				return _hammer(delta)
			"stone_take":
				return _stone_take(delta)
			"stone_deliver":
				return _stone_deliver(delta)
			"log_take":
				return _log_take(delta)
			"log_deliver":
				return _log_deliver(delta)
		return true

	# The digging of a blueprint that is dug (the pit saw): the shovel, at the digging spot, until the hole is done; then the shovel goes back.
	func _dig(delta: float) -> bool:
		if not bp.needs_digging():
			if ai.tools.holding() and ai.tools.held == WorkActions.tool_of(_dig_kind()) and not ai.tools.put_away(self, delta):
				return false
			phase = "decide"
			_spot = Vector2.INF
			new_target()
			return false
		var tk: int = ensure_tool(_dig_kind(), delta)
		if tk == 0:
			return false
		if tk == -2:
			return true
		if tk < 0:
			return abort(bp)
		if not _hammer_claimed:
			if not bp.try_claim(c):
				return give_up("busy", "Someone else is working on that blueprint.", bp)
			_hammer_claimed = true
		if _spot == Vector2.INF:
			_spot = bp.dig_spot_world().round()
			new_target()
			_arrived = false
		if not _arrived:
			if walk(_spot, delta):
				_arrived = true
				face(bp.global_position)
				_timer = interval(_dig_kind())
			elif unreachable:
				return give_up_unreachable(bp, "blueprint")
			return false
		face(bp.global_position)
		if swing(delta, _dig_kind()):
			WorkActions.dig(c.get_tree(), bp)
			# (the pickaxe wears per finished cell, not per blow: the mine entrance counts as a cell of digging for every 10 blows)
			if _dig_kind() == &"mining" and bp.dig_count % 10 == 0:
				ai.tools.wear_by(&"mining", ToolWear.dig_wear())
		return false

	func _decide() -> bool:
		if bp.needs_digging():
			phase = "dig"
			_spot = Vector2.INF
			new_target()
			return false
		if bp.is_supplied():
			phase = "hammer"
			_spot = Vector2.INF
			new_target()
			return false
		var tree: SceneTree = c.get_tree()
		if bp.planks_needed() > 0:
			src = Logistics.plank_source(tree, c.position)
			if src.is_empty():
				return give_up("materials", "Out of materials for the blueprint.", bp)
			if src["kind"] == "pile" and not src["node"].reserve():
				return false
			bp.planks_reserved += 1
			_plank_reserved = true
			_need_kind = &"plank"
			phase = "fetch"
			new_target()
			return false
		for kind in bp.materials_cost:
			if bp.material_missing(StringName(kind)) > 0:
				# a LARGE STONE is dragged on a rope (one thing at a time): the nearest loose one
				if StringName(kind) == &"large_stone":
					var stone: Node2D = Logistics.nearest_stone(tree, c.position)
					if stone == null:
						return give_up("materials", "No large stone.", bp)
					stone.set_meta(&"claimed_by", c)
					_stone = stone
					_stone_pick = Vector2.INF
					phase = "stone_take"
					new_target()
					return false
				# a LOG is dragged on the rope like a large stone: a loose one, else one out of Storage
				if StringName(kind) == &"log":
					if not _find_log():
						return give_up("materials", "No logs.", bp)
					_log_pick = Vector2.INF
					phase = "log_take"
					new_target()
					return false
				var it: Node2D = Logistics.material_source(tree, StringName(kind), c.position)
				# (nothing lying about: one out of a crate that has it)
				if it == null:
					var stocked: Dictionary = Logistics.crate_source(tree, StringName(kind), c.position)
					if not stocked.is_empty():
						_need_kind = StringName(kind)
						src = {"kind": "crate", "node": stocked["node"]}
						phase = "fetch"
						new_target()
						return false
				# (a saw blade may lie in a toolbox, put there by the Forge or by a person: it is fetched from there like a tool)
				if it == null and StringName(kind) == &"saw_blade":
					for box in tree.get_nodes_in_group("toolboxes"):
						if not box.is_carried() and box.tool_free(&"saw_blade") and box.reserve_tool(&"saw_blade", c):
							_box_reserved = box
							_need_kind = &"saw_blade"
							src = {"kind": "box", "node": box}
							phase = "fetch"
							new_target()
							return false
				if it == null:
					return give_up("materials", "Out of materials for the blueprint.", bp)
				it.set_meta(&"claimed_by", c)
				_item = it
				_need_kind = StringName(kind)
				src = {"kind": "item", "node": it}
				phase = "fetch"
				new_target()
				return false
		phase = "hammer"
		return false

	func _fetch(delta: float) -> bool:
		var node = src["node"]
		if node == null or not is_instance_valid(node):
			_drop_reservation()
			phase = "decide"
			return false
		# One thing in the hands at a time: a tool is set down before he takes it.
		if ai.free_hands(self, delta) != 1:
			return false
		var stop: Vector2 = node.global_position
		if src["kind"] == "box":
			stop = node.interact_point()
		elif src["kind"] == "crate":
			var access: Dictionary = Logistics.crate_access(node)
			if access.is_empty():
				_drop_reservation()
				phase = "decide"
				return false
			stop = access["door"]
		elif src["kind"] == "storage":
			stop = node.global_position + Logistics.STORAGE_STOP_OFFSET
		elif src["kind"] == "sawmill":
			stop = node.global_position + Logistics.SAWMILL_STOP_OFFSET
		if walk(stop.round(), delta):
			var got: bool = false
			match src["kind"]:
				"pile":
					node.take_reserved()
					got = true
				"storage":
					got = node.take_planks(1) > 0
				"sawmill":
					if node.planks_ready > 0:
						node.planks_ready -= 1
						got = true
				"box":
					got = node.take_reserved(&"saw_blade", c)
					_box_reserved = null
					if got:
						ai.set_carry(_need_kind, 1)
						ai.hands.durability = node.last_durability
						phase = "deliver"
						new_target()
						return false
				"crate":
					got = node.take_item(_need_kind, 1) > 0
					if got:
						node.open_lid()
				"item":
					node.remove_from_group("ground_items")
					node.remove_from_group("saw_blades")
					node.queue_free()
					_item = null
					got = true
			if not got:
				_drop_reservation()
				phase = "decide"
				return false
			ai.set_carry(_need_kind, 1)
			phase = "deliver"
			new_target()
		elif unreachable:
			_drop_reservation()
			return give_up_unreachable(node, "materials")
		return false

	# --- A large stone: walk to it, tie the rope on (the hands must be free), drag it to the blueprint's front and use it up.
	func _stone_take(delta: float) -> bool:
		if _stone == null or not is_instance_valid(_stone) or _stone.is_queued_for_deletion():
			_stone = null
			phase = "decide"
			return false
		if ai.free_hands(self, delta) != 1:
			return false
		if _stone_pick == Vector2.INF:
			_stone_pick = ai.dragger.pickup_point(_stone)
			new_target()
		if walk(_stone_pick, delta):
			ai.dragger.attach(_stone)
			ai.drag_tree = null
			_stone_attached = true
			c.flip_h = ai.dragger.pickup_away < 0.0
			phase = "stone_deliver"
			new_target()
		elif unreachable:
			return give_up_unreachable(_stone, "large stone")
		return false

	func _stone_deliver(delta: float) -> bool:
		if not ai.dragger.is_dragging():
			_stone_attached = false
			phase = "decide"
			return false
		if walk(_hand_over_spot(), delta):
			if bp.add_material(&"large_stone"):
				ai.dragger.release()
				AudioManager.play("stone_place", c.position)
			else:
				ai.dragger.drop()
				_stone.set_meta(&"claimed_by", null)
			_stone_attached = false
			_stone = null
			phase = "decide"
		elif unreachable:
			return give_up_unreachable(bp, "blueprint")
		return false

	# The nearest loose log (claimed for him), else a log out of the nearest Storage that has one (a log is made of it, as the pit saw job does). False when there is none.
	func _find_log() -> bool:
		var tree: SceneTree = c.get_tree()
		var t: Node2D = Logistics.nearest(Logistics.loose_logs(tree).filter(func(n) -> bool: return not ai.is_skipped(n)), c.position)
		if t != null:
			var trunk: Node2D = t.claim_log(c)
			if trunk != null:
				_log_tree = t
				_log_store = null
				_log_trunk = trunk
				return true
		var s: Node2D = Logistics.nearest(tree.get_nodes_in_group("storages").filter(func(st) -> bool: return st.logs_stored > 0), c.position)
		if s != null and s.take_log():
			_log_tree = null
			_log_store = s
			_log_trunk = Logistics.spawn_storage_log(s, c.get_parent())
			return true
		return false

	func _log_take(delta: float) -> bool:
		if _log_trunk == null or not is_instance_valid(_log_trunk):
			_log_trunk = null
			phase = "decide"
			return false
		if ai.free_hands(self, delta) != 1:
			return false
		if _log_pick == Vector2.INF:
			_log_pick = ai.dragger.pickup_point(_log_trunk)
			new_target()
		if walk(_log_pick, delta):
			ai.dragger.attach(_log_trunk)
			_log_attached = true
			ai.drag_tree = _log_tree
			c.flip_h = ai.dragger.pickup_away < 0.0
			phase = "log_deliver"
			new_target()
		elif unreachable:
			_return_log()
			return give_up_unreachable(bp, "log")
		return false

	func _log_deliver(delta: float) -> bool:
		if not ai.dragger.is_dragging():
			_log_attached = false
			phase = "decide"
			return false
		if walk(_hand_over_spot(), delta):
			if bp.add_material(&"log"):
				ai.dragger.release()
				if _log_tree != null and is_instance_valid(_log_tree):
					_log_tree.finish_log()
				elif _log_trunk != null and is_instance_valid(_log_trunk):
					_log_trunk.queue_free()
				ai.drag_tree = null
				AudioManager.play("stone_place", c.position)
			else:
				_return_log()
			_log_attached = false
			_log_trunk = null
			_log_tree = null
			_log_store = null
			phase = "decide"
		elif unreachable:
			_return_log()
			return give_up_unreachable(bp, "blueprint")
		return false

	# The log he has (on the rope or only claimed) goes back where it came from: to its tree's place on the ground, or into the Storage.
	func _return_log() -> void:
		var trunk: Node2D = _log_trunk
		if _log_attached and ai.dragger.is_dragging():
			trunk = ai.dragger.drop()
			ai.drag_tree = null
		if trunk != null and is_instance_valid(trunk):
			if _log_tree != null and is_instance_valid(_log_tree):
				_log_tree.return_log(trunk)
			elif _log_store != null and is_instance_valid(_log_store):
				_log_store.add_log()
				trunk.queue_free()
		_log_attached = false
		_log_trunk = null
		_log_tree = null
		_log_store = null

	func _drop_reservation() -> void:
		if _box_reserved != null and is_instance_valid(_box_reserved):
			_box_reserved.release_tool(&"saw_blade", c)
		_box_reserved = null
		if _plank_reserved and bp != null and is_instance_valid(bp):
			bp.planks_reserved = maxi(0, bp.planks_reserved - 1)
		_plank_reserved = false
		if _item != null and is_instance_valid(_item):
			_item.set_meta(&"claimed_by", null)
		_item = null

	# Is what he carries the last thing the blueprint wants (it can be hammered once it is delivered)?
	func _last_piece() -> bool:
		var kind: StringName = ai.carrying.get("kind", &"")
		if bp.planks_ready + (1 if kind == &"plank" else 0) < bp.plank_cost:
			return false
		for k in bp.materials_cost:
			if int(bp.materials_ready.get(k, 0)) + (1 if StringName(k) == kind else 0) < int(bp.materials_cost[k]):
				return false
		return true

	# Where he stands to hand things to the blueprint: beside it on the floor of its room, or in front of it outdoors.
	func _hand_over_spot() -> Vector2:
		if _room != null and is_instance_valid(_room):
			return _room_spot
		# (a pier is handed things at its root, on the shore)
		if bp.has_method("hand_over_spot"):
			return bp.hand_over_spot()
		return Logistics.front_spot(bp.global_position).round()

	func _deliver(delta: float) -> bool:
		# (His hands hold the piece, so no tool: the hammer is fetched once everything is delivered and the blueprint can be hammered.)
		if walk(_hand_over_spot(), delta):
			var kind: StringName = ai.carrying.get("kind", &"")
			var ok: bool = false
			if kind == &"plank":
				if _plank_reserved:
					bp.planks_reserved = maxi(0, bp.planks_reserved - 1)
					_plank_reserved = false
				ok = bp.deliver_plank()
				AudioManager.play("plank_drop", c.position)
			else:
				ok = bp.add_material(kind, ai.hands.durability) if kind == &"saw_blade" else bp.add_material(kind)
				if ok:
					AudioManager.play("pickup", c.position)
			if ok:
				ai.clear_carry()
			else:
				ai.drop_carry()
			phase = "decide"
		elif unreachable:
			return give_up_unreachable(bp, "blueprint")
		return false

	func _hammer(delta: float) -> bool:
		var tk: int = ensure_tool(&"hammer", delta)
		if tk == 0:
			return false
		if tk == -2:
			return true
		if tk < 0:
			return abort(bp)
		if not _hammer_claimed:
			if not bp.try_claim(c):
				return give_up("busy", "Someone else is working on that blueprint.", bp)
			_hammer_claimed = true
		if not bp.is_supplied():
			phase = "decide"
			return false
		if _spot == Vector2.INF:
			_spot = _hand_over_spot() if _room != null else bp.hammer_spot_world().round()
			new_target()
			_arrived = false
		if not _arrived:
			if walk(_spot, delta):
				_arrived = true
				face(bp.global_position)
				_timer = interval(&"hammer")
			elif unreachable:
				return give_up_unreachable(bp, "blueprint")
			return false
		face(bp.global_position)
		if swing(delta, &"hammer"):
			var r: Dictionary = WorkActions.hammer(c.get_tree(), bp)
			if r["finished"]:
				_done()
				return true
		return false

	func _done() -> void:
		if task.get("type", &"") == &"build":
			load("res://scripts/designation_mode.gd").clear_for(c.get_tree(), bp)
			task["blueprints"].erase(bp)
			task["done"] = int(task.get("done", 0)) + 1

	func release() -> void:
		_drop_reservation()
		if _log_trunk != null or _log_attached:
			_return_log()
		if _stone_attached and ai.dragger.is_dragging():
			ai.dragger.drop()
		_stone_attached = false
		if _stone != null and is_instance_valid(_stone):
			_stone.set_meta(&"claimed_by", null)
		_stone = null
		if _hammer_claimed and bp != null and is_instance_valid(bp):
			bp.release_claim(c)
		_hammer_claimed = false
		super.release()

# --- Deliver what is already in his hands (after an interruption) --------------------------------------------------------------

class CarryJob extends WorkJob:
	var inner: WorkJob = null

	func claim(colonist) -> bool:
		claimed_by = colonist
		var kind: StringName = ai.carrying.get("kind", &"")
		if kind == &"plank":
			# a blueprint that needs it, else Storage
			for b in Logistics.blueprints(c.get_tree()):
				if b.planks_needed() > 0 and not ai.is_skipped(b):
					var bj: BuildJob = BuildJob.new()
					bj.setup(c, task, role)
					bj.init_blueprint(b)
					if bj.claim_carried(colonist):
						inner = bj
						return true
			var dest: Dictionary = Logistics.plank_destination(c.get_tree(), c.position)
			if not dest.is_empty():
				var hj: HaulPlankJob = HaulPlankJob.new()
				hj.setup(c, task, role)
				hj.pile = null
				hj.dest = dest
				hj.phase = "to_dest"
				inner = hj
				hj.claimed_by = colonist
				return true
		elif kind == &"saw_blade":
			# a blueprint that wants it (the pit saw), else it is set down here
			for b in Logistics.blueprints(c.get_tree()):
				if b.material_missing(kind) > 0 and not ai.is_skipped(b):
					var sj: BuildJob = BuildJob.new()
					sj.setup(c, task, role)
					sj.init_blueprint(b)
					if sj.claim_carried_item(colonist):
						inner = sj
						return true
		elif kind != &"":
			var idest: Dictionary = Logistics.item_destination(c.get_tree(), kind, c.position)
			if not idest.is_empty():
				var ij: HaulItemJob = HaulItemJob.new()
				ij.setup(c, task, role)
				ij.dest = idest
				ij._kind = kind
				ij.phase = "to_door"
				ij.claimed_by = colonist
				inner = ij
				return true
		# a thing from the mine with no crate to take it: the yard
		var yard_job = load("res://scripts/mine_jobs.gd").carried_job(colonist, task, role)
		if yard_job != null:
			inner = yard_job
			return true
		# nowhere to put it: set it down here (when he is on his way to bed: beside his house)
		if ai.sleepy:
			ai.set_down_near_house()
		else:
			ai.drop_carry()
		return false

	func describe() -> String:
		return inner.describe() if inner != null else "Carrying"

	func execute(colonist, delta: float) -> bool:
		return inner.execute(colonist, delta) if inner != null else true

	func release() -> void:
		if inner != null:
			inner.release()
		super.release()

# --- Haul a large stone to the Storage's yard (the Hauler) -------------------------------------------------------------------------

class StoneYardJob extends WorkJob:
	var stone: Node2D = null
	var _pick: Vector2 = Vector2.INF
	var _dest: Dictionary = {}
	var _attached: bool = false

	func init_stone(s: Node2D) -> StoneYardJob:
		stone = s
		target = s
		return self

	func claim(colonist) -> bool:
		if stone == null or not is_instance_valid(stone) or stone.is_claimed():
			return false
		# (a stone already in the yard is only fetched for a blueprint that needs it)
		_dest = Logistics.stone_destination(c.get_tree(), c.position, ai)
		if _dest.has("here") or (stone.in_yard and not _dest.has("bp")):
			return false
		stone.set_meta(&"claimed_by", colonist)
		claimed_by = colonist
		phase = "take"
		new_target()
		return true

	func describe() -> String:
		return "Hauling a large stone"

	func execute(_colonist, delta: float) -> bool:
		if stone == null or not is_instance_valid(stone) or stone.is_queued_for_deletion():
			return true
		match phase:
			"take":
				if ai.free_hands(self, delta) != 1:
					return false
				if _pick == Vector2.INF:
					_pick = ai.dragger.pickup_point(stone)
					new_target()
				if walk(_pick, delta):
					ai.dragger.attach(stone)
					ai.drag_tree = null
					_attached = true
					c.flip_h = ai.dragger.pickup_away < 0.0
					phase = "deliver"
					new_target()
				elif unreachable:
					return give_up_unreachable(stone, "large stone")
			"deliver":
				# the destination is looked at again on the way: a blueprint that got its stones meanwhile sends it to the yard
				if _dest.has("bp") and (not is_instance_valid(_dest["bp"]) or _dest["bp"].material_missing(&"large_stone") <= 0):
					_dest = Logistics.stone_destination(c.get_tree(), c.position, ai)
					new_target()
				if _dest.has("here"):
					ai.dragger.drop()
					stone.set_meta(&"claimed_by", null)
					_attached = false
					return true
				if walk(_dest["spot"], delta):
					if _dest.has("bp") and _dest["bp"].add_material(&"large_stone"):
						ai.dragger.release()
						AudioManager.play("stone_place", c.position)
					else:
						var put: Node2D = ai.dragger.drop()
						if _dest.has("yard"):
							put.position = _dest["yard"]
							put.rotation = 0.0
							put.in_yard = true
						put.set_meta(&"claimed_by", null)
					_attached = false
					return true
				elif unreachable:
					return give_up_unreachable(stone, "place for the stone")
		return false

	func release() -> void:
		if _attached and ai.dragger.is_dragging():
			ai.dragger.drop()
		_attached = false
		if stone != null and is_instance_valid(stone):
			stone.set_meta(&"claimed_by", null)
		super.release()

# --- Quarry a boulder, then haul the stone (the Quarryman task) --------------------------------------------------------------------------
# NOT a role: a task any colonist can be given (the Orders panel's "Quarry these boulders", marked for him or for Anyone) and one the Builder takes up by himself when a blueprint
# needs large stones and there are none (BuilderQuarry). Phases: "quarry" (the PICKAXE from the toolbox, walk to the boulder, swing: one swing is one action tick of wear for the
# pickaxe, boulder.strikes_per_charge() swings are one charge) -> the charge gives a large stone (claimed for him at once) -> "stone_take" (the pickaxe goes BACK to the toolbox first:
# one held thing at a time, then the rope goes on the stone) -> "stone_deliver" (a blueprint that needs a large stone, else the Storage's yard, else it is put down where he stands).
# The next job fetches the pickaxe again for the next charge.

class QuarryJob extends WorkJob:
	var boulder: Node2D = null
	var _stone: Node2D = null
	var _stone_pick: Vector2 = Vector2.INF
	var _stand: Vector2 = Vector2.INF
	var _arrived: bool = false
	var _claimed: bool = false
	var _attached: bool = false
	var _dest: Dictionary = {}

	func init_boulder(b: Node2D) -> QuarryJob:
		boulder = b
		target = b
		return self

	func claim(colonist) -> bool:
		if boulder == null or not is_instance_valid(boulder) or boulder.is_queued_for_deletion() or boulder.charges <= 0:
			return false
		if not boulder.try_claim(colonist):
			return false
		_claimed = true
		claimed_by = colonist
		phase = "quarry"
		new_target()
		return true

	func primary_tool() -> StringName:
		return WorkActions.tool_of(&"quarry") if phase == "quarry" else &""

	func describe() -> String:
		match phase:
			"stone_take", "stone_deliver":
				return HeavyItem.hauling_text(&"large_stone") + suffix()
		return "Quarrying a boulder" + suffix()

	func suffix() -> String:
		if task.get("type", &"") == &"quarry":
			return " (%d marked left)" % task["boulders"].size()
		return ""

	func execute(_colonist, delta: float) -> bool:
		match phase:
			"quarry":
				return _quarry(delta)
			"stone_take":
				return _take(delta)
			"stone_deliver":
				return _deliver(delta)
		return true

	func _quarry(delta: float) -> bool:
		if boulder == null or not is_instance_valid(boulder) or boulder.is_queued_for_deletion() or boulder.charges <= 0:
			return true
		var tk: int = ensure_tool(&"quarry", delta)
		if tk == 0:
			return false
		if tk == -2:
			return true
		if tk < 0:
			return abort(boulder)
		if _stand == Vector2.INF:
			_stand = (boulder.global_position + Vector2(0, 12)).round()
			new_target()
			_arrived = false
		if not _arrived:
			if walk(_stand, delta):
				_arrived = true
				face(boulder.global_position)
				_timer = interval(&"quarry")
			elif unreachable:
				return give_up_unreachable(boulder, "boulder")
			return false
		face(boulder.global_position)
		if swing(delta, &"quarry"):
			# (the blow's spark and sound; the progress is kept on the boulder, so a pickaxe that has to go for repair loses nothing)
			boulder.colonist_swings += 1
			boulder.strike_effects()
			if boulder.colonist_swings >= boulder.strikes_per_charge():
				boulder.colonist_swings = 0
				ai.tools.wear_charge()
				_stone = boulder.complete_charge(c)
				boulder.release_claim(c)
				_claimed = false
				if task.get("type", &"") == &"quarry":
					task["done"] = int(task.get("done", 0)) + 1
				if _stone == null:
					return true
				phase = "stone_take"
				_stone_pick = Vector2.INF
				new_target()
		return false

	func _take(delta: float) -> bool:
		if _stone == null or not is_instance_valid(_stone) or _stone.is_queued_for_deletion():
			_stone = null
			return true
		# the pickaxe is set down before the rope goes on (one thing at a time)
		var free: int = ai.free_hands(self, delta)
		if free == 0:
			return false
		if free < 0:
			_stone.set_meta(&"claimed_by", null)
			_stone = null
			return true
		if _stone_pick == Vector2.INF:
			_stone_pick = ai.dragger.pickup_point(_stone)
			new_target()
		if walk(_stone_pick, delta):
			ai.dragger.attach(_stone)
			ai.drag_tree = null
			_attached = true
			c.flip_h = ai.dragger.pickup_away < 0.0
			phase = "stone_deliver"
			_dest = {}
			new_target()
		elif unreachable:
			return give_up_unreachable(_stone, "large stone")
		return false

	# Where the stone goes: a blueprint outdoors that needs one, else the Storage's yard, else here.
	func _choose_dest() -> Dictionary:
		return Logistics.stone_destination(c.get_tree(), c.position, ai)

	func _deliver(delta: float) -> bool:
		if not ai.dragger.is_dragging():
			_attached = false
			return true
		if _dest.is_empty():
			_dest = _choose_dest()
			new_target()
		if _dest.has("bp") and (not is_instance_valid(_dest["bp"]) or _dest["bp"].material_missing(&"large_stone") <= 0):
			_dest = {}
			return false
		if walk(_dest["spot"], delta):
			var put: Node2D = null
			if _dest.has("bp"):
				if _dest["bp"].add_material(&"large_stone"):
					ai.dragger.release()
					AudioManager.play("stone_place", c.position)
				else:
					put = ai.dragger.drop()
			elif _dest.has("yard"):
				put = ai.dragger.drop()
				put.position = _dest["yard"]
				put.rotation = 0.0
				put.in_yard = true
			else:
				put = ai.dragger.drop()
			if put != null and is_instance_valid(put):
				put.set_meta(&"claimed_by", null)
			_attached = false
			_stone = null
			return true
		elif unreachable:
			return give_up("unreachable_stone_dest", "Cannot reach the place for the stone.")
		return false

	func release() -> void:
		if _attached and ai.dragger.is_dragging():
			ai.dragger.drop()
		_attached = false
		if _stone != null and is_instance_valid(_stone):
			_stone.set_meta(&"claimed_by", null)
		_stone = null
		if boulder != null and is_instance_valid(boulder):
			boulder.release_claim(c)
			# a boulder with no charge left is done with: its mark goes
			if boulder.charges <= 0 and task.get("type", &"") == &"quarry":
				load("res://scripts/designation_mode.gd").clear_for(c.get_tree(), boulder)
				task["boulders"].erase(boulder)
		_claimed = false
		super.release()

# --- Fetch a loose tool (the Hauler; the toolbox is the tool's place) -------------------------------------------------------------------------------
# A tool lying about (the player set it down, a job dropped it) is walked to and picked up with the colonist's hands free; the order AI then sees a tool in his hands that no job of his
# needs and the ordinary ReturnToolJob puts it in a toolbox, durability and all.

class StrayToolJob extends WorkJob:
	var tool_node: Node2D = null
	var _kind: StringName = &""

	func init_tool(n: Node2D) -> StrayToolJob:
		tool_node = n
		target = n
		_kind = Logistics.tool_kind_of(n)
		return self

	func claim(colonist) -> bool:
		if tool_node == null or not is_instance_valid(tool_node) or tool_node.is_queued_for_deletion() or _kind == &"":
			return false
		var who = (tool_node.get_meta(&"tool_reserved_by") if tool_node.has_meta(&"tool_reserved_by") else null)
		if who != null and is_instance_valid(who) and who != colonist:
			return false
		if Logistics.toolbox_for(c.get_tree(), _kind, c.position) == null:
			return false
		tool_node.set_meta(&"tool_reserved_by", colonist)
		claimed_by = colonist
		phase = "take"
		new_target()
		return true

	func describe() -> String:
		return "Fetching the %s" % String(_kind).replace("_", " ")

	func execute(_colonist, delta: float) -> bool:
		if tool_node == null or not is_instance_valid(tool_node) or tool_node.is_queued_for_deletion():
			return true
		var free: int = ai.free_hands(self, delta)
		if free == 0:
			return false
		if free < 0:
			return abort(tool_node)
		if walk(tool_node.global_position.round(), delta):
			var dur: int = int(tool_node.durability) if "durability" in tool_node else -1
			var amount: int = tool_node.amount() if tool_node.has_method("amount") else 1
			tool_node.remove_from_group("hammers")
			tool_node.remove_from_group("shovels")
			tool_node.remove_from_group("axes")
			tool_node.remove_from_group("ground_items")
			tool_node.queue_free()
			AudioManager.play("pickup", c.position)
			ai.hands.pick_up(_kind, 1, true, dur)
			ai.hands.amount = amount
			ai.tools.source_box = null
			ai.tools.touch()
			tool_node = null
			return true
		elif unreachable:
			return give_up_unreachable(tool_node, "tool")
		return false

	func release() -> void:
		if tool_node != null and is_instance_valid(tool_node) and (tool_node.get_meta(&"tool_reserved_by") if tool_node.has_meta(&"tool_reserved_by") else null) == c:
			tool_node.set_meta(&"tool_reserved_by", null)
		super.release()

# --- Put the tool back ----------------------------------------------------------------------------------------------------------

class ReturnToolJob extends WorkJob:
	func claim(colonist) -> bool:
		claimed_by = colonist
		is_return = true
		phase = "walk"
		new_target()
		return true

	func describe() -> String:
		return "Putting the %s back" % String(ai.tools.held).replace("_", " ")

	func execute(colonist, delta: float) -> bool:
		if not ai.tools.holding():
			return true
		# (he gave up putting it back: it stays in his hands, "Hands full" has been said)
		if ai.tools.return_gave_up:
			return true
		return ai.tools.put_away(self, delta)

# --- Choosing a job ---------------------------------------------------------------------------------------------------------------

# The next job for this colonist, claimed and ready: what is in his hands, then the tasks, then the roles. null = nothing to do.
static func pick(colonist) -> JobBoardScript.Job:
	var ai: Node = colonist.order_ai
	var orders = colonist.orders
	if not ai.carrying.is_empty():
		var cj: CarryJob = CarryJob.new()
		cj.setup(colonist, {}, &"")
		if cj.claim(colonist):
			return cj
	# (after a load: the job he was on first, if it can still be done)
	if not ai.resume_goal.is_empty():
		var goal: Dictionary = ai.resume_goal
		ai.resume_goal = {}
		var resumed: RefCounted = load("res://scripts/world_saver.gd").resume_job(colonist, goal)
		if resumed != null:
			return resumed
	for task in orders.tasks.duplicate():
		var job: JobBoardScript.Job = _task_job(colonist, task)
		if job != null:
			return job
	# the shared designations ("Anyone"): a free colonist takes one when he has none of his own to do
	if colonist.colony != null and colonist.colony.anyone != null and orders.stance == colonist.Orders.Stance.FREE:
		for task in colonist.colony.anyone.orders.tasks.duplicate():
			var shared: JobBoardScript.Job = _task_job(colonist, task)
			if shared != null:
				return shared
	for role in orders.roles:
		var rj: JobBoardScript.Job = _role_job(colonist, role)
		if rj != null:
			return rj
	# nothing left to saw: "Done sawing." once after a spell of it
	if ai.sawn > 0:
		ai.sawn = 0
		ai.report("Done sawing.")
	return null

static func _live(list: Array, ai: Node) -> Array:
	return list.filter(func(n) -> bool: return is_instance_valid(n) and not ai.is_skipped(n))

# --- Looking for work outwards ------------------------------------------------------------------------------------------------------------
#
# The candidates are tried in the order of the walk (or of the straight distance) from him, found ring by ring in the SpatialIndex, or picked out of a list of marks one
# least at a time: nothing is sorted and, for the things of the world, nothing past the one he takes is looked at. SpatialIndex.first_that settles ties the old way.

# A search by the walk from him, by the straight distance squared.
static func _by_walk(colonist) -> SpatialIndex.Ranked:
	var tree: SceneTree = colonist.get_tree()
	var from: Vector2 = colonist.position
	return SpatialIndex.Ranked.new(SpatialIndex.world(), Logistics.walk_origin(tree, from), func(_n: Node, pos: Vector2) -> float: return Logistics.travel_cost(tree, from, pos), Logistics.walk_base(tree, from), false)

static func _by_distance(colonist) -> SpatialIndex.Ranked:
	var from: Vector2 = colonist.position
	return SpatialIndex.Ranked.new(SpatialIndex.world(), from, func(n: Node, _pos: Vector2) -> float: return from.distance_squared_to(n.position), 0.0, true)

# The things of `list` taking part in a search.
static func _listed(ranked: SpatialIndex.Ranked, list: Array) -> SpatialIndex.Ranked:
	for n in list:
		ranked.add_extra(n, null, n.global_position)
	return ranked

# The whole list sorted by the walk / by the straight distance (the old way: settles ties, and what the self-check compares with).
static func _sorted_by_walk(colonist, list: Array) -> Array:
	var tree: SceneTree = colonist.get_tree()
	var order: Array = list.duplicate()
	order.sort_custom(func(a: Node2D, b: Node2D) -> bool: return Logistics.travel_cost(tree, colonist.position, a.global_position) < Logistics.travel_cost(tree, colonist.position, b.global_position))
	return order

static func _sorted_by_distance(colonist, list: Array) -> Array:
	var order: Array = list.duplicate()
	order.sort_custom(func(a: Node2D, b: Node2D) -> bool: return colonist.position.distance_squared_to(a.position) < colonist.position.distance_squared_to(b.position))
	return order

static func _as_candidates(nodes: Array) -> Array:
	return nodes.map(func(n) -> Dictionary: return {"node": n, "tag": null})

# Runs a search: `sorted()` gives the old fully sorted node list (used for ties, and for everything with the debug switch), `attempt(node)` returns the job or null.
static func _first_job(ranked: SpatialIndex.Ranked, sorted: Callable, attempt: Callable):
	if SpatialIndex.full_scan:
		for n in sorted.call():
			var job = attempt.call(n)
			if job != null:
				return job
		return null
	return SpatialIndex.first_that(ranked, func() -> Array: return _as_candidates(sorted.call()), func(cand: Dictionary): return attempt.call(cand["node"]))

# Is a task's list finished (the colonist reports and the task goes)?
static func _finish_task(colonist, task: Dictionary, text: String) -> void:
	colonist.orders.tasks.erase(task)
	if colonist.colony != null and colonist.colony.anyone != null:
		colonist.colony.anyone.orders.tasks.erase(task)
	colonist.order_ai.report(text)

static func _task_job(colonist, task: Dictionary) -> JobBoardScript.Job:
	var ai: Node = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	match task["type"]:
		&"chop":
			# trees that are gone, or fully dealt with (down, trimmed and their log delivered), leave the list
			task["trees"] = task["trees"].filter(func(t) -> bool: return is_instance_valid(t) and not (t.is_delimbed() and t.logs_ready == 0 and t.log_claimed_by == null))
			if task["trees"].is_empty():
				_finish_task(colonist, task, "Done chopping.")
				return null
			var live: Array = _live(task["trees"], ai)
			# (a tree needs the axe unless it is only a log now)
			if not live.is_empty() and live.any(func(t) -> bool: return t.is_standing() or t.is_felled()) and not ai.tools.can_start(WorkActions.tool_of(&"chop")):
				return null
			var chosen = _first_job(_listed(_by_distance(colonist), live), func() -> Array: return _sorted_by_distance(colonist, live), func(t):
				var job: ChopJob = ChopJob.new()
				job.setup(colonist, task, &"")
				job.init_tree(t, true)
				return job if job.claim(colonist) else null)
			if chosen != null:
				return chosen
		&"saw":
			var pit = task.get("saw")
			if pit == null or not is_instance_valid(pit):
				_finish_task(colonist, task, "Done sawing.")
				return null
			# the planks it made first, then the next log
			var stack: Node2D = _pile_near(pit, tree, colonist)
			if stack != null:
				var hj: HaulPlankJob = HaulPlankJob.new()
				hj.setup(colonist, task, &"")
				hj.init_pile(stack)
				if hj.claim(colonist):
					return hj
			if not ai.is_skipped(pit):
				var sj: SawJob = SawJob.new()
				sj.setup(colonist, task, &"")
				sj.init_pit(pit)
				if sj.claim(colonist):
					return sj
			if pit.state == pit.State.EMPTY and Logistics.loose_logs(tree).is_empty() and not _storage_has_logs(tree) and stack == null:
				# (finished, or there were no logs at all: SawJob.claim has said so already)
				var sawed: bool = int(task.get("done", 0)) > 0 or ai.sawn > 0
				ai.sawn = 0
				_finish_task(colonist, task, "Done sawing." if sawed else "")
		&"haul":
			var zone: Rect2 = task["zone"]
			var hj2: JobBoardScript.Job = _haul_job(colonist, task, &"", zone)
			if hj2 != null:
				return hj2
			if _zone_has_work(tree, zone) == false:
				_finish_task(colonist, task, "Done hauling.")
		&"quarry":
			# boulders that are gone (rubble now) leave the list
			task["boulders"] = task["boulders"].filter(func(b) -> bool: return is_instance_valid(b) and not b.is_queued_for_deletion() and b.charges > 0)
			if task["boulders"].is_empty():
				_finish_task(colonist, task, "Done quarrying.")
				return null
			var marked: Array = _live(task["boulders"], ai)
			if not marked.is_empty() and not ai.tools.can_start(WorkActions.tool_of(&"quarry")):
				return null
			var quarry = _first_job(_listed(_by_distance(colonist), marked), func() -> Array: return _sorted_by_distance(colonist, marked), func(bq):
				var qj: QuarryJob = QuarryJob.new()
				qj.setup(colonist, task, &"")
				qj.init_boulder(bq)
				return qj if qj.claim(colonist) else null)
			if quarry != null:
				return quarry
		&"dig":
			# the dig order: the same dig job as the Miner role's, for the cells marked in the mine, until none is left (mine_jobs.gd, task_job)
			return load("res://scripts/mine_jobs.gd").task_job(colonist, task)
		&"build":
			task["blueprints"] = task["blueprints"].filter(func(b) -> bool: return is_instance_valid(b) and not b.is_finished())
			if task["blueprints"].is_empty():
				_finish_task(colonist, task, "Done building.")
				return null
			var marks: Array = _live(task["blueprints"], ai)
			if not marks.is_empty() and not ai.tools.can_start(WorkActions.tool_of(&"build")):
				return null
			var build = _first_job(_listed(_by_walk(colonist), marks), func() -> Array: return _sorted_by_walk(colonist, marks), func(b):
				var bj: BuildJob = BuildJob.new()
				bj.setup(colonist, task, &"")
				bj.init_blueprint(b)
				return bj if bj.claim(colonist) else null)
			if build != null:
				return build
	return null

# The Builder's quarry: when the blueprints outdoors still miss more large stones than there are in the world, he quarries the nearest boulder with a charge left.
static func _builder_quarry(colonist, bps: Array) -> JobBoardScript.Job:
	var ai: Node = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	var missing: int = 0
	for b in bps:
		if Logistics.room_of(tree, b.global_position) == null:
			missing += b.material_missing(&"large_stone")
	if missing <= 0:
		return null
	var stones: int = 0
	for s in tree.get_nodes_in_group("large_stones"):
		if not s.is_queued_for_deletion():
			stones += 1
			# (enough of them: how many more there are does not matter)
			if stones >= missing:
				return null
	var wanted := func(b) -> bool: return b.charges > 0 and (b.claimed_by == null or not is_instance_valid(b.claimed_by)) and not ai.is_skipped(b)
	var ranked: SpatialIndex.Ranked = _by_walk(colonist)
	ranked.add_kind("boulders", wanted)
	var sorted := func() -> Array: return _sorted_by_walk(colonist, tree.get_nodes_in_group("boulders").filter(wanted))
	if (sorted.call().is_empty() if SpatialIndex.full_scan else not ranked.has_any()):
		return null
	if not ai.tools.can_start(WorkActions.tool_of(&"quarry")):
		return null
	return _first_job(ranked, sorted, func(bq):
		var qj: QuarryJob = QuarryJob.new()
		qj.setup(colonist, {}, &"builder")
		qj.init_boulder(bq)
		return qj if qj.claim(colonist) else null)

static func _storage_has_logs(tree: SceneTree) -> bool:
	for s in tree.get_nodes_in_group("storages"):
		if s.logs_stored > 0:
			return true
	return false

# A pile of planks lying by the pit saw (what it made), when Storage has room for them.
static func _pile_near(pit: Node2D, tree: SceneTree, colonist) -> Node2D:
	var ai: Node = colonist.order_ai
	# (The planks the pit saw makes lie in a pile beside it, already stacked. Only a colonist who is also a Hauler carries them to Storage.)
	if not colonist.orders.has_role(&"hauler") or Logistics.plank_destination(tree, colonist.position).is_empty():
		return null
	var piles: Array = SpatialIndex.near(tree, "plank_piles", [pit.global_position], STACK_RADIUS_PX).filter(func(p) -> bool: return p.available() > 0 and p.global_position.distance_to(pit.global_position) <= STACK_RADIUS_PX and not ai.is_skipped(p))
	return Logistics.nearest(piles, colonist.position)

static func _zone_has_work(tree: SceneTree, zone: Rect2) -> bool:
	for t in Logistics.loose_logs(tree):
		if zone.has_point(t.log_node().global_position):
			return true
	for p in Logistics.free_piles(tree):
		if zone.has_point(p.global_position):
			return true
	for i in Logistics.crate_items(tree):
		if zone.has_point(i.global_position) and (i.get_meta(&"claimed_by") if i.has_meta(&"claimed_by") else null) == null:
			return true
	return false

# The nearest loose log / plank pile / crate item (inside `zone` when given) that has somewhere to go, as a job.
static func _haul_job(colonist, task: Dictionary, role: StringName, zone: Rect2 = Rect2()) -> JobBoardScript.Job:
	return haul_try(colonist, zone, func(cand: Dictionary): return _haul_attempt(colonist, task, role, cand))

# Offers what a hauler may carry to `attempt(candidate)` in the order of the walk, until it takes one (returns what it returned, else null).
static func haul_try(colonist, zone: Rect2, attempt: Callable):
	if SpatialIndex.full_scan:
		for cand in haul_candidates(colonist, zone):
			var scanned = attempt.call(cand)
			if scanned != null:
				return scanned
		return null
	var ranked: SpatialIndex.Ranked = haul_search(colonist, zone)
	# a tool lying about is only fetched back to the toolbox when there is nothing else to carry
	if not ranked.has_any():
		for cand in _stray_candidates(colonist, zone):
			var tool_job = attempt.call(cand)
			if tool_job != null:
				return tool_job
		return null
	return SpatialIndex.first_that(ranked, func() -> Array: return haul_candidates(colonist, zone), attempt)

# What a hauler may carry, looked for ring by ring from him: the same things haul_candidates lists.
static func haul_search(colonist, zone: Rect2) -> SpatialIndex.Ranked:
	var ai: Node = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	var zoned: bool = zone.size != Vector2.ZERO
	var ranked: SpatialIndex.Ranked = _by_walk(colonist)
	ranked.add_kind("logs", func(t) -> bool: return t.is_delimbed() and t.logs_ready > 0 and t.log_claimed_by == null and t.log_node() != null and not ai.is_skipped(t) and (not zoned or zone.has_point(t.log_node().global_position)), "log")
	ranked.add_kind("plank_piles", func(p) -> bool: return p.available() > 0 and not ai.is_skipped(p) and (not zoned or zone.has_point(p.global_position)), "plank")
	var item_ok := func(i) -> bool:
		if i.is_queued_for_deletion() or not i.visible or i.get_parent() is Node2D and i.get_parent().is_in_group("tables") or MineInterior.at_point(i.global_position) != null:
			return false
		return not ai.is_skipped(i) and (i.get_meta(&"claimed_by") if i.has_meta(&"claimed_by") else null) == null and (not zoned or zone.has_point(i.global_position))
	for type in Logistics.CRATE_ITEMS:
		ranked.add_kind("item:%s" % type, item_ok, "item")
	# the ore and the stone lying in the mine (nobody digs them out for himself: the Hauler brings them out one at a time)
	for mi in load("res://scripts/mine_jobs.gd").hauler_items(colonist):
		if not zoned:
			ranked.add_extra(mi, "mine_item", mi.global_position)
	var wanted: Array = [null]
	var any_storage: bool = tree.get_first_node_in_group("storages") != null
	ranked.add_kind("large_stones", func(st) -> bool:
		if st.is_queued_for_deletion() or st.is_claimed() or ai.is_skipped(st) or (zoned and not zone.has_point(st.global_position)):
			return false
		if not st.in_yard and any_storage:
			return true
		if wanted[0] == null:
			wanted[0] = _stone_wanted(tree)
		return wanted[0], "stone")
	return ranked

# Does a blueprint outdoors still need a large stone?
static func _stone_wanted(tree: SceneTree) -> bool:
	for bp_node in Logistics.blueprints(tree):
		if bp_node.material_missing(&"large_stone") > 0 and Logistics.room_of(tree, bp_node.global_position) == null:
			return true
	return false

# Everything a hauler may carry, sorted by the walk (the old way: settles ties, and what the self-check compares with).
static func haul_candidates(colonist, zone: Rect2) -> Array:
	var ai: Node = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	var zoned: bool = zone.size != Vector2.ZERO
	var candidates: Array = []
	for t in Logistics.loose_logs(tree):
		if not ai.is_skipped(t) and (not zoned or zone.has_point(t.log_node().global_position)):
			candidates.append({"node": t, "tag": "log", "pos": t.log_node().global_position})
	for p in Logistics.free_piles(tree):
		if not ai.is_skipped(p) and (not zoned or zone.has_point(p.global_position)):
			candidates.append({"node": p, "tag": "plank", "pos": p.global_position})
	for i in Logistics.crate_items(tree):
		if not ai.is_skipped(i) and (i.get_meta(&"claimed_by") if i.has_meta(&"claimed_by") else null) == null and (not zoned or zone.has_point(i.global_position)):
			candidates.append({"node": i, "tag": "item", "pos": i.global_position})
	for mi in load("res://scripts/mine_jobs.gd").hauler_items(colonist):
		if not zoned:
			candidates.append({"node": mi, "tag": "mine_item", "pos": mi.global_position})
	# large stones: those outside the Storage's yard go there (a Storage must be there), and any one goes to a blueprint that needs one
	var stone_wanted: bool = _stone_wanted(tree)
	for st in tree.get_nodes_in_group("large_stones"):
		if st.is_queued_for_deletion() or st.is_claimed() or ai.is_skipped(st) or (zoned and not zone.has_point(st.global_position)):
			continue
		if (not st.in_yard and not tree.get_nodes_in_group("storages").is_empty()) or stone_wanted:
			candidates.append({"node": st, "tag": "stone", "pos": st.global_position})
	if candidates.is_empty():
		return _stray_candidates(colonist, zone)
	return _by_cost(colonist, candidates)

static func _stray_candidates(colonist, zone: Rect2) -> Array:
	var ai: Node = colonist.order_ai
	var zoned: bool = zone.size != Vector2.ZERO
	var candidates: Array = []
	for tn in Logistics.stray_tools(colonist.get_tree(), colonist.position):
		if not ai.is_skipped(tn) and (not zoned or zone.has_point(tn.global_position)):
			candidates.append({"node": tn, "tag": "tool", "pos": tn.global_position})
	return _by_cost(colonist, candidates)

static func _by_cost(colonist, candidates: Array) -> Array:
	var tree: SceneTree = colonist.get_tree()
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Logistics.travel_cost(tree, colonist.position, a["pos"]) < Logistics.travel_cost(tree, colonist.position, b["pos"]))
	return candidates

# One candidate: the job for it, claimed, or null.
static func _haul_attempt(colonist, task: Dictionary, role: StringName, cand: Dictionary):
	var ai: Node = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	var job: WorkJob = null
	match cand["tag"]:
		"log":
			var cj: ChopJob = ChopJob.new()
			cj.setup(colonist, task, role)
			cj.init_tree(cand["node"], true, true)
			job = cj
		"plank":
			var pj: HaulPlankJob = HaulPlankJob.new()
			pj.setup(colonist, task, role)
			pj.init_pile(cand["node"])
			job = pj
		"item":
			var ij: HaulItemJob = HaulItemJob.new()
			ij.setup(colonist, task, role)
			ij.init_item(cand["node"])
			job = ij
		"stone":
			var sj: StoneYardJob = StoneYardJob.new()
			sj.setup(colonist, task, role)
			sj.init_stone(cand["node"])
			job = sj
		"mine_item":
			var mj = load("res://scripts/mine_jobs.gd").MineHaulJob.new()
			mj.setup(colonist, task, role)
			mj.init_item(cand["node"])
			job = mj
		"tool":
			var tj: StrayToolJob = StrayToolJob.new()
			tj.setup(colonist, task, role)
			tj.init_tool(cand["node"])
			job = tj
	if cand["tag"] == "log" and Logistics.log_destination(tree, colonist.position, true).is_empty():
		ai.fail("nowhere", "Nowhere to store it.")
		ai.skip(cand["node"], SKIP_SECONDS)
		return null
	return job if job.claim(colonist) else null

static func _role_job(colonist, role: StringName) -> JobBoardScript.Job:
	var ai: Node = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	match role:
		&"lumberjack":
			var wanted := func(t) -> bool: return (t.is_standing() or t.is_felled()) and t.claimed_by == null and t.global_position.distance_to(colonist.position) <= ROLE_RADIUS_PX and not ai.is_skipped(t)
			var ranked: SpatialIndex.Ranked = _by_distance(colonist)
			ranked.max_radius = ROLE_RADIUS_PX
			ranked.add_kind("trees", wanted)
			var sorted := func() -> Array: return _sorted_by_distance(colonist, SpatialIndex.near(tree, "trees", [colonist.position], ROLE_RADIUS_PX).filter(wanted))
			if (not sorted.call().is_empty() if SpatialIndex.full_scan else ranked.has_any()) and not ai.tools.can_start(WorkActions.tool_of(&"chop")):
				return null
			var felling = _first_job(ranked, sorted, func(t):
				var job: ChopJob = ChopJob.new()
				job.setup(colonist, {}, role)
				job.init_tree(t, true)
				return job if job.claim(colonist) else null)
			if felling != null:
				return felling
		&"sawyer":
			var pits: Array = _live(tree.get_nodes_in_group("pit_saws").filter(func(p) -> bool: return p.is_built()), ai)
			pits.sort_custom(func(a: Node2D, b: Node2D) -> bool: return colonist.position.distance_squared_to(a.position) < colonist.position.distance_squared_to(b.position))
			for pit in pits:
				var stack: Node2D = _pile_near(pit, tree, colonist)
				if stack != null:
					var hj: HaulPlankJob = HaulPlankJob.new()
					hj.setup(colonist, {}, role)
					hj.init_pile(stack)
					if hj.claim(colonist):
						return hj
				var sj: SawJob = SawJob.new()
				sj.setup(colonist, {}, role)
				sj.init_pit(pit)
				if sj.claim(colonist):
					return sj
			# felled trees are not logs yet: they must be trimmed first (the Lumberjack's work)
			if not pits.is_empty() and Logistics.loose_logs(tree).is_empty() and not _storage_has_logs(tree) and SpatialIndex.any_felled(tree):
				ai.fail("untrimmed", "The trees need delimbing first.")
		&"hauler":
			return _haul_job(colonist, {}, role)
		&"farmer":
			return load("res://scripts/farm_jobs.gd").pick(colonist)
		&"cook":
			return load("res://scripts/cook_jobs.gd").pick(colonist)
		&"smith":
			return load("res://scripts/smith_jobs.gd").pick(colonist)
		&"miner":
			return load("res://scripts/mine_jobs.gd").pick(colonist)
		&"builder":
			var bps: Array = _live(Logistics.blueprints(tree), ai)
			# a blueprint needs large stones and there are none (or too few): the Builder quarries one first (the Quarryman task, not a role of its own)
			var quarrying: JobBoardScript.Job = _builder_quarry(colonist, bps)
			if quarrying != null:
				return quarrying
			if not bps.is_empty() and not ai.tools.can_start(WorkActions.tool_of(&"build")):
				return null
			var building = _first_job(_listed(_by_walk(colonist), bps), func() -> Array: return _sorted_by_walk(colonist, bps), func(b):
				var bj: BuildJob = BuildJob.new()
				bj.setup(colonist, {}, role)
				bj.init_blueprint(b)
				return bj if bj.claim(colonist) else null)
			if building != null:
				return building
	return null

# Counts for the status line of a task: how many things are left.
static func task_left(task: Dictionary) -> int:
	match task["type"]:
		&"chop":
			return task["trees"].size()
		&"build":
			return task["blueprints"].size()
		&"quarry":
			return task["boulders"].size()
	return 0

# --- Why not: for the job log (colonist_order_ai.debug_job_log) ----------------------------------------------------------------------

static func explain(colonist) -> Array:
	var out: Array = []
	var ai: Node = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	if colonist.orders.has_work() and not ai.work_allowed():
		out.append("work paused: stance is %s" % colonist.orders.name_now())
	var pits: Array = tree.get_nodes_in_group("pit_saws").filter(func(p) -> bool: return p.is_built())
	var loose: int = Logistics.loose_logs(tree).size()
	var in_storage: int = 0
	for st in tree.get_nodes_in_group("storages"):
		in_storage += st.logs_stored
	var kinds_needed: Array = []
	for task in colonist.orders.tasks:
		match task["type"]:
			&"chop":
				var claimable: int = task["trees"].filter(func(t) -> bool: return is_instance_valid(t) and t.claimed_by == null and not ai.is_skipped(t)).size()
				out.append("task chop: %d marked, %d free to take" % [task["trees"].size(), claimable])
				kinds_needed.append(&"chop")
			&"saw":
				var pit = task.get("saw")
				out.append("task saw: pit %s, state %s, %d loose logs, %d in Storage" % ["gone" if pit == null or not is_instance_valid(pit) else "ok", str(pit.State.keys()[pit.state]) if pit != null and is_instance_valid(pit) else "-", loose, in_storage])
			&"haul":
				out.append("task haul: zone has work %s" % _zone_has_work(tree, task["zone"]))
			&"build":
				out.append("task build: %d blueprints, %d not skipped" % [task["blueprints"].size(), _live(task["blueprints"], ai).size()])
				kinds_needed.append(&"build")
			&"quarry":
				out.append("task quarry: %d boulders marked, %d not skipped" % [task["boulders"].size(), _live(task["boulders"], ai).size()])
				kinds_needed.append(&"quarry")
			&"dig":
				var mroom: MineInterior = MineInterior.instance
				out.append(("task dig: %d cells marked, %d open, %d waiting" % [mroom.marks_count(), mroom.open_count(), mroom.waiting_count()]) if mroom != null and is_instance_valid(mroom) else "task dig: no mine")
	for role in colonist.orders.roles:
		match role:
			&"lumberjack":
				var n: int = tree.get_nodes_in_group("trees").filter(func(t) -> bool: return (t.is_standing() or t.is_felled()) and t.claimed_by == null and t.global_position.distance_to(colonist.position) <= ROLE_RADIUS_PX).size()
				out.append("lumberjack: %d trees within %d px" % [n, int(ROLE_RADIUS_PX)])
				kinds_needed.append(&"chop")
			&"sawyer":
				var states: Array = pits.map(func(p) -> String: return str(p.State.keys()[p.state]))
				out.append("sawyer: %d built pit saws %s, %d loose logs, %d logs in Storage, %d felled trees (not trimmed)" % [pits.size(), str(states), loose, in_storage, tree.get_nodes_in_group("trees").filter(func(t) -> bool: return t.is_felled()).size()])
			&"hauler":
				out.append("hauler: %d loose logs, %d free planks, %d crate items; log place %s, plank place %s" % [loose, Logistics.free_piles(tree).size(), Logistics.crate_items(tree).size(), not Logistics.log_destination(tree, colonist.position, true).is_empty(), not Logistics.plank_destination(tree, colonist.position).is_empty()])
			&"cook":
				out.append("cook: %s; target %d; pending loaves %d" % [load("res://scripts/cook_jobs.gd").summary(tree, colonist), colonist.colony.bread_target, load("res://scripts/cook_jobs.gd").pending(load("res://scripts/cook_jobs.gd").tally(tree), ai)])
			&"farmer":
				var fm: Node2D = load("res://scripts/plot_manager.gd").get_for(tree)
				out.append("farmer: %d zone cells (%s); seeds in stock %d, sheaves in stock %d (reserve %d)" % [fm.farm_cells.size(), fm.farm_summary(), load("res://scripts/farm_jobs.gd").seeds_in_stock(tree, ai), load("res://scripts/farm_jobs.gd").sheaves_in_stock(tree), colonist.colony.farm_seed_reserve])
			&"smith":
				var forge_list: Array = tree.get_nodes_in_group("forges")
				var worst: Dictionary = load("res://scripts/smith_jobs.gd").worst_tool(colonist)
				out.append("smith: %d forges; most worn tool %s; queue %d; iron %d" % [forge_list.size(), (str(worst["kind"]) + " " + str(int(float(worst["fraction"]) * 100.0)) + "%") if not worst.is_empty() else "none under 50%", forge_list[0].queue_total() if not forge_list.is_empty() else 0, forge_list[0].stock(&"iron_ingot") if not forge_list.is_empty() else 0])
			&"builder":
				var all_bps: Array = Logistics.blueprints(tree)
				out.append("builder: %d blueprints (%d in rooms of buildings)" % [all_bps.size(), all_bps.filter(func(b) -> bool: return Logistics.room_of(tree, b.global_position) != null).size()])
				kinds_needed.append(&"build")
	for k in kinds_needed:
		var tool: StringName = WorkActions.tool_of(k)
		if tool != &"" and colonist.colony.friend_needs_tools and ai.tools.held != tool:
			out.append("%s needs the %s: %s" % [k, tool, ai.tools.why_none(tool) if ai.tools.source_for(tool)["type"] == "none" else "available (%s)" % ai.tools.source_for(tool)["type"]])
	return out
