class_name MineJobs
extends RefCounted

# THE MINER'S WORK (the "Miner" role, Assist copying the player in the mine, and the Hauler carrying what lies in the mine). The cells to dig are the DIG MARKS the player made (the Dig designation,
# MineInterior.marks): shared by everybody, saved with the mine; only a Miner digs them (and an Assist copy near the player).
#
#   DIG (MineDigJob): he fetches a pickaxe from the toolbox (one held item: what he held goes back first), takes up to Colony.miner_torch_pocket torches along, walks into the mine through the
#     doorway (the same door transition as a house), to a floor cell next to the NEAREST mark that can be reached, faces it and digs it with the player's dig_time, wear (2 per cell: the pickaxe in
#     his hands wears per dug cell), animation (the mining one), sounds and yields (MineInterior.colonist_strike / colonist_finish; the player's dig_cell makes the floor and the ore). A mark is
#     claimed by ONE digger at a time (MineInterior.claims) and released when done, when the mark goes, when the job ends. A mark that touches no floor he can walk to waits ("Waiting for the way to
#     open") and is dug in order, nearest to the doorway first, as the cells in front open. When he digs a tunnel at least Colony.torch_spacing cells from the nearest light and has a torch in his
#     pocket, he sets it at his feet (an instant) and goes on; with none he goes on in the dark ("No torches", said once). Digging never needs light.
#   HAUL (MineHaulJob): the ore and stone his digging drops (and any loose thing in the mine) go out ONE AT A TIME (one held item: the pickaxe goes back into the toolbox outside first, the things
#     are carried out one by one to a crate in Storage, or to a stack beside the Storage's door, or beside the entrance when there is no Storage, then the pickaxe is fetched again): when there are
#     no more marks he can reach, or when more than Colony.ore_batch things lie near him. So a run of marks is dug first and the haul comes in batches. The Hauler role takes the loose things of the
#     mine the same way (heavy items never go through the doorway: they are not ground items).
#   NEEDS: hungry or sleepy underground he finishes the cell in hand (MineDigJob.finish_then_stop), puts the pickaxe in the toolbox and what he carries away, walks out, and eats or sleeps; then he
#     walks back in (the pick comes round again). Messages, each once while it lasts: "No dig marks", "No usable pickaxe in the toolbox", "No torches", "Cannot reach the mine", "Waiting for the way to open".
#   EFFICIENCY: the same rule as the other roles (rest and hunger, friend_work_efficiency 0.8, 1.15 for a settler whose background is Miner).

const WorkJobs = preload("res://scripts/work_jobs.gd")
const WorkActions = preload("res://scripts/work_actions.gd")
const Logistics = preload("res://scripts/logistics.gd")
const Items = preload("res://scripts/items.gd")
const GroundPlacement = preload("res://scripts/ground_placement.gd")

const SKIP_SECONDS: float = 30.0
# What every dig order and the Miner role say while there is no mine entrance (the player builds it: mine_site.gd).
const NO_MINE_TEXT: String = "Build a mine entrance first"
# Loose things within this many pixels of him count as "near him" for the ore batch.
const NEAR_PX: float = 130.0
const TORCH_PAUSE: float = 0.4

static func _now() -> float:
	return Time.get_ticks_msec() / 1000.0

# The message, said once while the condition lasts (the hover line keeps it): forgotten when the condition is gone.
static func said(ai, key: String, text: String) -> void:
	var first: bool = not ai.mine_said.has(key)
	ai.mine_said[key] = true
	ai.fail("mine_" + key, text, first)

static func cleared(ai, key: String) -> void:
	ai.mine_said.erase(key)

static func room_of_world() -> MineInterior:
	var room: MineInterior = MineInterior.instance
	return room if room != null and is_instance_valid(room) else null

# --- What lies in the mine ---------------------------------------------------------------------------------------------------------

# The loose things in the mine nobody has a hand on (ore, stone), for him or the Hauler. Tools and the like are none of his business here (they go back by the stray-tool job).
static func free_loose(room: MineInterior, ai) -> Array:
	var out: Array = []
	for it in room.loose_items():
		if not [&"iron_ore", &"flat_stone"].has(it.kind):
			continue
		if (it.get_meta(&"claimed_by") if it.has_meta(&"claimed_by") else null) != null:
			continue
		if ai != null and ai.is_skipped(it):
			continue
		out.append(it)
	return out

static func loose_near(items: Array, at: Vector2) -> int:
	var n: int = 0
	for it in items:
		if it.global_position.distance_to(at) <= NEAR_PX:
			n += 1
	return n

# For the Hauler role: the loose mine things as candidates.
static func hauler_items(colonist) -> Array:
	var room: MineInterior = room_of_world()
	if room == null or colonist.get_tree().get_first_node_in_group("mine_entrances") == null:
		return []
	return free_loose(room, colonist.order_ai)

# Where a thing from the mine goes: a crate that takes it, else a stack in the yard (beside the Storage's door; beside the entrance when there is no Storage).
static func destination(tree: SceneTree, kind: StringName, from: Vector2) -> Dictionary:
	if kind != &"flat_stone":
		var d: Dictionary = Logistics.item_destination(tree, kind, from)
		if not d.is_empty():
			return d
	var spot: Vector2 = Logistics.stone_yard_spot(tree, from)
	if spot == Vector2.INF:
		var entrance: Node = tree.get_first_node_in_group("mine_entrances")
		if entrance == null:
			return {}
		var want: Vector2 = entrance.door_position() + Vector2(34.0, 22.0)
		spot = GroundPlacement.find_free_ground_near(tree, want, Vector2(14, 10), GroundPlacement.MAP, 90.0)
		if spot == Vector2.INF:
			spot = want.round()
	return {"spot": spot, "yard": true}

# A carried ore or stone with no crate for it: the job that brings it to the yard (CarryJob falls back to this).
static func carried_job(colonist, task: Dictionary, role: StringName) -> RefCounted:
	var kind: StringName = colonist.order_ai.carrying.get("kind", &"")
	if not [&"iron_ore", &"flat_stone"].has(kind):
		return null
	var dest: Dictionary = destination(colonist.get_tree(), kind, colonist.position)
	if dest.is_empty() or not dest.has("yard"):
		return null
	var hj: MineHaulJob = MineHaulJob.new()
	hj.setup(colonist, task, role)
	hj.dest = dest
	hj.kind = kind
	hj.phase = "to_spot"
	hj.claimed_by = colonist
	return hj

# --- Choosing the job ----------------------------------------------------------------------------------------------------------

# The Miner role's next job: a batch of loose things first when more than ore_batch lie near him (or when no mark can be dug), else the nearest mark; the loose things when no mark is left.
static func pick(colonist) -> RefCounted:
	var ai: Node = colonist.order_ai
	var room: MineInterior = room_of_world()
	var tree: SceneTree = colonist.get_tree()
	if room == null or tree.get_first_node_in_group("mine_entrances") == null:
		said(ai, "no_mine", NO_MINE_TEXT)
		ai.mine_waiting = false
		return null
	cleared(ai, "no_mine")
	var entrance: Node = room.building
	if entrance == null or not is_instance_valid(entrance):
		return null
	if ai.is_skipped(entrance):
		return null
	var colony: Node = colonist.colony
	var loose: Array = free_loose(room, ai)
	var here: Vector2 = colonist.position if room.rect_world().has_point(colonist.position) else room.cell_centre(room.layout["door_cell"])
	if loose.is_empty():
		ai.mine_hauling = false
	elif ai.mine_hauling or loose_near(loose, here) > int(colony.ore_batch):
		# (a batch: once begun it goes on until nothing is left lying, so the pickaxe is swapped once)
		ai.mine_hauling = true
		var hj: RefCounted = _haul_job(colonist, loose, room)
		if hj != null:
			return hj
	ai.mine_waiting = false
	if room.marks_count() > 0:
		cleared(ai, "no_marks")
		var dj: MineDigJob = MineDigJob.new()
		dj.setup(colonist, {}, &"miner")
		if dj.claim(colonist):
			cleared(ai, "waiting")
			ai.mine_waiting = false
			return dj
		if room.open_count() == 0 or room.waiting_count() == room.marks_count():
			said(ai, "waiting", "Waiting for the way to open")
			ai.mine_waiting = true
	elif loose.is_empty():
		said(ai, "no_marks", "No dig marks")
		ai.mine_waiting = false
	if not loose.is_empty():
		ai.mine_hauling = true
		var hj2: RefCounted = _haul_job(colonist, loose, room)
		if hj2 != null:
			return hj2
	return null

# --- The DIG ORDER (the one-off "Dig these cells" button): any colonist, the Miner role or not ----------------------------------------------------------------

# The dig order's next job: the same dig job as the Miner role's (the cells, the pickaxe from the toolbox, the torches, the wear, the claims), until no mark is left; then the order is done ("Done digging.")
# and he goes back to his roles and his stance. What cannot be done is said (the HUD once, his hover line while it lasts) and the order stays or ends, never silently.
static func task_job(colonist, task: Dictionary) -> RefCounted:
	var ai: Node = colonist.order_ai
	var room: MineInterior = room_of_world()
	var tree: SceneTree = colonist.get_tree()
	if room == null or tree.get_first_node_in_group("mine_entrances") == null:
		WorkJobs._finish_task(colonist, task, NO_MINE_TEXT)
		return null
	if room.marks_count() == 0:
		WorkJobs._finish_task(colonist, task, "Done digging." if int(task.get("done", 0)) > 0 else "No cells are marked to dig.")
		return null
	var entrance: Node = room.building
	if entrance == null or not is_instance_valid(entrance) or ai.is_skipped(entrance):
		return null
	var dj: MineDigJob = MineDigJob.new()
	dj.setup(colonist, task, &"")
	if dj.claim(colonist):
		cleared(ai, "waiting")
		return dj
	# (no pickaxe: said by the claim, "No usable pickaxe in the toolbox"; the order waits for one)
	if not dj._has_pickaxe():
		return null
	# (a pickaxe, but no cell to take: every open mark is being dug by somebody else - wait for them - or none can be reached at all: say so and end the order)
	if room.open_count() == 0:
		WorkJobs._finish_task(colonist, task, "Cannot dig: no marked cell can be reached (dig toward it, or mark the rock in front).")
	return null

# What the dig order cannot do right now, for the HUD when it is given ("" = nothing in the way). The order is given all the same (he does it when he can) - only the lack of a mine or of marks refuses it.
static func order_warning(colonist) -> String:
	var name_: String = colonist.display_name if colonist.get("display_name") != null else "He"
	if colonist.get("dead") == true:
		return "%s is gone." % name_
	if colonist.has_method("is_asleep") and (colonist.is_asleep() or colonist.state == colonist.State.SLEEPING_OUTSIDE or colonist.state == colonist.State.ON_BED):
		return "%s is asleep: he will start digging when he wakes up." % name_
	if not colonist.order_ai.work_allowed():
		return "%s is %s: the dig order waits until he is free." % [name_, "following you" if colonist.orders.stance == colonist.Orders.Stance.FOLLOW else "assisting you"]
	if not (colonist.order_ai.tools.held == &"pickaxe" or colonist.order_ai.tools.has_source(&"pickaxe")):
		return "No usable pickaxe in the toolbox: %s cannot dig until there is one." % name_
	return ""

# Gives `who` (a colonist, or the shared "Anyone") the dig order for the cells marked in the mine. "" when it was given; else the reason it was refused (said on the HUD too): no mine, no marks.
# Anything in the way that is only for a while (asleep, following, no pickaxe yet) is said, and the order stands.
static func give_order(who, say: bool = true) -> String:
	var tree: SceneTree = who.get_tree()
	var hud: Node = tree.get_first_node_in_group("hud")
	var room: MineInterior = room_of_world()
	var refusal: String = ""
	if who.has_method("scared_refusal") and who.scared_refusal() != "":
		refusal = who.scared_refusal()
	elif room == null or tree.get_first_node_in_group("mine_entrances") == null:
		refusal = NO_MINE_TEXT
	elif room.marks_count() == 0:
		refusal = "No cells are marked to dig."
	if refusal != "":
		if say and hud != null:
			hud.say(refusal)
		return refusal
	var had: bool = not who.orders.task_of(&"dig").is_empty()
	who.orders.ensure_task(&"dig")
	if say and hud != null:
		var colony: Node = tree.get_first_node_in_group("colony")
		var is_anyone: bool = colony != null and colony.anyone == who
		var n: int = room.marks_count()
		var warning: String = ""
		if not is_anyone:
			warning = order_warning(who)
		var who_name: String = "Anyone free" if is_anyone else who.display_name
		var line: String = "%s will dig the %d marked cell%s." % [who_name, n, "" if n == 1 else "s"]
		if had:
			line = "%s already has the dig order." % who_name
		hud.say(line if warning == "" else warning)
	return ""

# Takes the dig order off `who` (or "Anyone"): whoever is on it lets go of his claims and the pickaxe he had reserved at once, and the order leaves the lists.
static func cancel_order(who, say: bool = true) -> bool:
	var tree: SceneTree = who.get_tree()
	var task: Dictionary = who.orders.task_of(&"dig")
	if task.is_empty():
		return false
	who.orders.tasks.erase(task)
	var colony: Node = tree.get_first_node_in_group("colony")
	if colony != null and colony.anyone != null:
		colony.anyone.orders.tasks.erase(task)
	for col in tree.get_nodes_in_group("colonists"):
		var wj = col.order_ai.work_job if col.get("order_ai") != null else null
		if wj != null and wj is MineDigJob and is_same(wj.task, task):
			wj.release()
			col.order_ai.work_job = null
			col.order_ai.waypoints_reset()
	var hud: Node = tree.get_first_node_in_group("hud")
	if say and hud != null:
		var is_anyone: bool = colony != null and colony.anyone == who
		hud.say("%s: the dig order is cancelled." % ("Anyone free" if is_anyone else who.display_name))
	return true

# Assist: the marks near the player only (and the pickaxe from the toolbox). null = none, he stays near the player.
static func pick_assist(colonist, player: Node2D) -> RefCounted:
	var room: MineInterior = room_of_world()
	if room == null or room.marks_count() == 0:
		return null
	var dj: MineDigJob = MineDigJob.new()
	dj.setup(colonist, {}, &"")
	dj.near_point = player.global_position
	dj.near_radius = float(colonist.colony.miner_assist_radius_cells) * float(MineInterior.CELL)
	if dj.claim(colonist):
		dj.assisting = true
		return dj
	return null

static func _haul_job(colonist, loose: Array, room: MineInterior) -> RefCounted:
	var ai: Node = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	var sorted: Array = loose.duplicate()
	sorted.sort_custom(func(a: Node2D, b: Node2D) -> bool: return Logistics.travel_cost(tree, colonist.position, a.global_position) < Logistics.travel_cost(tree, colonist.position, b.global_position))
	for it in sorted:
		var j: MineHaulJob = MineHaulJob.new()
		j.setup(colonist, {}, &"miner")
		j.init_item(it)
		if j.claim(colonist):
			return j
	return null

# --- The dig job -------------------------------------------------------------------------------------------------------------------

class MineDigJob extends WorkJobs.WorkJob:
	var room: MineInterior = null
	var cell: Vector2i = MineInterior.NO_CELL
	var stand: Vector2i = MineInterior.NO_CELL
	var near_point: Vector2 = Vector2.INF
	var near_radius: float = INF
	var assisting: bool = false
	var dug: int = 0
	var _stop_after: bool = false
	var _arrived: bool = false
	var _grab_done: bool = false

	func primary_tool() -> StringName:
		return &"pickaxe"

	func describe() -> String:
		match phase:
			"fetch":
				return "Fetching the pickaxe"
			"to_cell":
				return "Going to dig"
			"torch":
				return "Setting a torch"
		return "Digging"

	func suffix() -> String:
		return " (%d marked left)" % room.marks_count() if room != null else ""

	# Is there a pickaxe he can have (in his hands or to take)? Said once when there is not.
	func _has_pickaxe() -> bool:
		if ai.tools.held == &"pickaxe" or ai.tools.has_source(&"pickaxe"):
			MineJobs.cleared(ai, "pickaxe")
			return true
		MineJobs.said(ai, "pickaxe", "No usable pickaxe in the toolbox")
		return false

	func claim(colonist) -> bool:
		room = MineJobs.room_of_world()
		if room == null:
			return false
		if not _has_pickaxe():
			return false
		var got: Dictionary = room.claim_cell(colonist, colonist.position, near_point, near_radius, ai.mine_skip)
		if got.is_empty():
			return false
		cell = got["cell"]
		stand = got["stand"]
		claimed_by = colonist
		phase = "to_cell" if ai.tools.held == &"pickaxe" else "fetch"
		new_target()
		return true

	func execute(_colonist, delta: float) -> bool:
		if room == null or not is_instance_valid(room):
			return true
		match phase:
			"fetch":
				return _fetch(delta)
			"to_cell":
				return _to_cell(delta)
			"dig":
				return _dig(delta)
			"torch":
				_timer -= delta
				if _timer > 0.0:
					ai.working = true
					return false
				return _next_cell()
		return true

	# Hungry or sleepy: the cell in hand is finished, then the job ends (the order AI puts his things away and walks him out). True when it has ended.
	func finish_then_stop(delta: float) -> bool:
		if phase != "dig":
			return true
		_stop_after = true
		return execute(c, delta)

	func _fetch(delta: float) -> bool:
		var had: bool = ai.tools.held == &"pickaxe"
		var tk: int = ensure_tool(&"mining", delta)
		if tk == 0:
			return false
		if tk == -2:
			return true
		if tk < 0:
			return abort(null)
		if not had:
			_grab_torches()
		phase = "to_cell"
		new_target()
		return false

	# The torches he takes along (from the box the pickaxe came out of): up to miner_torch_pocket, if torches are to be set at all.
	func _grab_torches() -> void:
		if not bool(c.colony.miner_places_torches):
			return
		var box: Node = ai.tools.source_box
		if box == null or not is_instance_valid(box):
			return
		var want: int = int(c.colony.miner_torch_pocket) - ai.pocket_torches
		while want > 0 and box.count_of(&"torch") > 0:
			var idx: int = -1
			for i in box.contents.size():
				if box.contents[i]["kind"] == &"torch":
					idx = i
					break
			if idx < 0:
				break
			box.take_item(idx)
			ai.pocket_torches += 1
			want -= 1

	func _to_cell(delta: float) -> bool:
		if not room.claim_valid(c, cell):
			return true
		var tk: int = ensure_tool(&"mining", delta)
		if tk == -2:
			return true
		if tk < 0:
			return abort(null)
		if tk == 0:
			return false
		if walk(room.stand_point(stand, cell), delta):
			_arrived = true
			face(room.cell_centre(cell))
			phase = "dig"
		elif unreachable:
			# (out of the mine: the doorway cannot be reached; in it: no way over the floor to that cell)
			if not ai.in_mine():
				return give_up("mine_unreachable", "Cannot reach the mine", room.building)
			ai.mine_skip[cell] = MineJobs._now() + SKIP_SECONDS
			room.release_claims_of(c)
			failed = true
			return true
		return false

	func _dig(delta: float) -> bool:
		if not room.claim_valid(c, cell):
			# (the mark was taken off, or the player took the cell over: his claim is gone at once; what he dug stays in the cell)
			return true
		# (moved off his place - a push, a load, the floor under him changed: he goes back to it)
		if c.position.distance_to(room.stand_point(stand, cell)) > 16.0:
			phase = "to_cell"
			new_target()
			return false
		face(room.cell_centre(cell))
		if swing(delta, &"mining"):
			if room.colonist_strike(c, cell):
				room.colonist_finish(c, cell)
				dug += 1
				if not task.is_empty():
					task["done"] = int(task.get("done", 0)) + 1
				MineJobs.cleared(ai, "no_marks")
				return _after_cell()
		elif not ai.tools.can_use(&"mining"):
			# the pickaxe is worn out: it goes back (the order AI sends it), the cell keeps its progress
			return true
		return false

	# A cell is dug: a torch if the tunnel has gone dark for torch_spacing cells and he has one, then the next mark (the nearest he can reach), else the job is done.
	func _after_cell() -> bool:
		var colony: Node = c.colony
		var here: Vector2i = room.cell_of(c.position)
		if bool(colony.miner_places_torches) and room.dark_gap(here) >= int(colony.torch_spacing):
			if ai.pocket_torches > 0:
				if room.place_torch_for(here):
					ai.pocket_torches -= 1
					phase = "torch"
					_timer = TORCH_PAUSE
					c.pose_idle()
					return false
			else:
				MineJobs.said(ai, "torches", "No torches")
		return _next_cell()

	func _next_cell() -> bool:
		if _stop_after:
			return true
		# more than ore_batch things lie near him: the run stops here and the haul begins (the pick comes round at once)
		if role == &"miner" and not assisting and MineJobs.loose_near(MineJobs.free_loose(room, ai), c.position) > int(c.colony.ore_batch):
			return true
		var got: Dictionary = room.claim_cell(c, c.position, near_point, near_radius, ai.mine_skip)
		if got.is_empty():
			return true
		cell = got["cell"]
		stand = got["stand"]
		phase = "to_cell"
		new_target()
		return false

	func release() -> void:
		if room != null and is_instance_valid(room):
			room.release_claims_of(c)
		# (a pickaxe he had reserved in the box and has not taken is let go with the job)
		if ai != null and ai.tools.reserving() and ai.tools.held == &"":
			ai.tools.release_reservation()
		super.release()

# --- The haul job: one thing out of the mine at a time -------------------------------------------------------------------------------

class MineHaulJob extends WorkJobs.WorkJob:
	var item: Node2D = null
	var kind: StringName = &""
	var dest: Dictionary = {}
	var inner: WorkJobs.HaulItemJob = null

	func init_item(i: Node2D) -> MineHaulJob:
		item = i
		target = i
		return self

	func describe() -> String:
		match phase:
			"to_item":
				return "Fetching %s from the mine" % (Items.name_of(item.kind).to_lower() if item != null and is_instance_valid(item) else "ore")
		return "Carrying %s out of the mine" % Items.name_of(kind).to_lower() if kind != &"" else "Carrying it out of the mine"

	func claim(colonist) -> bool:
		if item == null or not is_instance_valid(item) or item.is_queued_for_deletion():
			return false
		if (item.get_meta(&"claimed_by") if item.has_meta(&"claimed_by") else null) != null:
			return false
		kind = item.kind
		dest = MineJobs.destination(c.get_tree(), kind, c.position)
		if dest.is_empty():
			ai.fail("nowhere", "Nowhere to store it.")
			ai.skip(item, SKIP_SECONDS)
			return false
		item.set_meta(&"claimed_by", colonist)
		claimed_by = colonist
		phase = "to_item"
		new_target()
		return true

	func execute(colonist, delta: float) -> bool:
		match phase:
			"to_item":
				if item == null or not is_instance_valid(item) or item.is_queued_for_deletion():
					return true
				# (a tool in his hands is set down first: one thing in his hands; underground it is laid at the mine's doorway)
				var free: int = ai.free_hands(self, delta)
				if free == 0:
					return false
				if free < 0:
					return abort(item)
				if walk(item.global_position.round(), delta):
					kind = item.kind
					ai.set_carry(kind, item.amount())
					item.remove_from_group("ground_items")
					item.queue_free()
					item = null
					dest = MineJobs.destination(c.get_tree(), kind, c.position)
					if dest.is_empty():
						ai.drop_carry()
						return give_up("nowhere", "Nowhere to store it.")
					if dest.has("node"):
						inner = WorkJobs.HaulItemJob.new()
						inner.setup(c, task, role)
						inner.dest = dest
						inner._kind = kind
						inner.phase = "to_door"
						inner.claimed_by = colonist
						phase = "inner"
					else:
						phase = "to_spot"
					new_target()
				elif unreachable:
					if ai.in_mine():
						return give_up("mine_unreachable_item", "Cannot reach it.", item)
					return give_up("mine_unreachable", "Cannot reach the mine", c.get_tree().get_first_node_in_group("mine_entrances"))
				return false
			"inner":
				if inner == null:
					return true
				return inner.execute(colonist, delta) or inner.failed
			"to_spot":
				if walk(dest["spot"].round(), delta):
					ai.drop_carry(true, dest["spot"])
					return true
				elif unreachable:
					return give_up("unreachable_yard", "Cannot reach the place for it.")
				return false
		return true

	func release() -> void:
		if inner != null:
			inner.release()
			inner = null
		if item != null and is_instance_valid(item):
			item.set_meta(&"claimed_by", null)
		super.release()
