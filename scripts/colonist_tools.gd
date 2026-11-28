extends Node

# THE TOOLS OF ONE COLONIST: what he holds, where a tool for a job comes from, and when it goes back. A child of the colonist's order AI
# (ai.tools). With Colony.friend_needs_tools on (the default) a job that needs a tool (ToolConfig.job_tools) cannot start without one.
#
#  FETCH (ensure): a tool he is not holding is looked for first in a toolbox (nearest first), then as a loose tool lying within
#    ToolConfig.tool_fetch_radius_px. He RESERVES it (toolbox.reserve_tool / the loose tool's "tool_reserved_by" meta: no other colonist
#    takes it, and the toolbox panel refuses it), walks to it and takes it: from the toolbox in tool_take_seconds with the lid open
#    (it is then lent to him: the panel shows "Axe (with Friend)"), a loose one by picking it up. If I pick a loose tool up first, I win and
#    he looks again.
#  NO TOOL: he does not start that work and says why once: "No axe available.", "The axe is in your hands.", "The toolbox is being
#    carried." The hover line keeps saying it; he looks again whenever the pick of a job comes round (well within tool_recheck_seconds),
#    so he starts the moment the tool turns up (when I put the axe back in the box), and no message is repeated until it has been available.
#  KEEP AND RETURN (wants_return / ReturnToolJob in work_jobs.gd): he keeps it while there is work for it and puts it back in the box it came
#    from (else the nearest box with room, else beside the nearest box, else where he stands) when nothing needed it for
#    tool_return_idle_seconds, when his roles / tasks / stance no longer need it, before he sleeps, or when I ask for it (recall_tool).
#    Dead or collapsed, he drops it where he stands (drop_here).
#  WEAR (tool_wear.gd): the durability travels with the tool (hands.durability: box -> hands -> box / ground). He takes the BEST tool of a kind and never one at 15 % or less
#    while a better one exists (a box with only worn ones is "No usable axe", said once). One unit of wear is lost per action tick (wear(), called by the shared swing). A
#    tool that reaches the repair line while in use is finished for the action in hand, then goes back to the box ("Axe needs repair", once) and he fetches the best one
#    there is. A tool at 0 % cannot be used ("The axe is worn out", once). Worn tools stay in the box; the Smith (smith_jobs.gd) mends them.

const ToolConfig = preload("res://scripts/tool_config.gd")
const PlankPiles = preload("res://scripts/plank_piles.gd")
const Items = preload("res://scripts/items.gd")
const GroundPlacement = preload("res://scripts/ground_placement.gd")

# The group a loose tool lies in (the hammer, shovel and axe have their own, the others are ground items of that kind).
const LOOSE_GROUPS: Dictionary = {&"hammer": "hammers", &"shovel": "shovels", &"axe": "axes"}

var c: Node2D = null
var ai: Node = null

# The tool in his hands: a read-only view of the one hands slot (ColonistOrderAI.hands); picking up and putting down go through that slot.
var hands: CharacterHands = null
var held: StringName:
	get:
		return hands.tool() if hands != null else &""
	set(_value):
		CharacterHands.report("ColonistTools.held is read-only (the one hands slot is ColonistOrderAI.hands)")
var source_box: Node2D = null
# While a Smith's job has a worn tool in his hands (to mend it at the Forge) it is not sent back to the box as "not needed" (smith_jobs.gd sets and clears it).
var repair_hold: StringName = &""
var idle: float = 0.0
var force_return: bool = false
var recall_after_strikes: int = -1
var return_gave_up: bool = false
var _res: Dictionary = {}
var _taking: float = -1.0
var _blocked: Dictionary = {}

func setup(colonist: Node2D, order_ai: Node) -> void:
	c = colonist
	ai = order_ai
	hands = order_ai.hands
	name = "Tools"

func cfg() -> Resource:
	return ToolConfig.cfg()

func enabled() -> bool:
	return c.colony != null and c.colony.friend_needs_tools

# --- Where a tool can come from ------------------------------------------------------------------------------------------------

func _boxes() -> Array:
	return c.get_tree().get_nodes_in_group("toolboxes")

# Loose tools of this kind lying near him that nobody has reserved.
func _loose(kind: StringName, mode: StringName = &"best") -> Array:
	var out: Array = []
	var near: float = cfg().tool_fetch_radius_px
	var nodes: Array = c.get_tree().get_nodes_in_group(LOOSE_GROUPS[kind]) if LOOSE_GROUPS.has(kind) else c.get_tree().get_nodes_in_group("ground_items").filter(func(n) -> bool: return n.kind == kind)
	# (a seed bag with seeds in it is better than an empty one)
	if kind == &"seed_bag" and nodes.any(func(n) -> bool: return n.amount() > 0):
		nodes = nodes.filter(func(n) -> bool: return n.amount() > 0)
	for n in nodes:
		if n.is_queued_for_deletion() or (n.get_parent() != null and n.get_parent().is_in_group("tables")):
			continue
		var who = (n.get_meta(&"tool_reserved_by") if n.has_meta(&"tool_reserved_by") else null)
		if who != null and is_instance_valid(who) and who != c:
			continue
		# (a loose tool at 15 % or less is not taken for a new job; the Smith asks for the worn ones)
		var n_dur: int = int(n.durability) if "durability" in n else -1
		if mode == &"worst":
			if not ToolWear.smith_wants(kind, n_dur):
				continue
		elif not ToolWear.usable(kind, n_dur):
			continue
		# (one he set down himself to take up a load is his to find again, however far he has gone)
		var mine: bool = n.has_meta(&"set_down_by") and n.get_meta(&"set_down_by") == c
		if mine or n.global_position.distance_to(c.position) <= near:
			out.append(n)
	return out

# {"type": "box" / "loose" / "none", "node"} for the nearest place this tool can be had now.
func source_for(kind: StringName, mode: StringName = &"best") -> Dictionary:
	# the one HE set down to pick something up, while it lies within reach of a fetch: he takes that back before any other (else a spare from the toolbox would leave his lying about)
	var own: Node2D = null
	var own_d: float = cfg().tool_fetch_radius_px * cfg().tool_fetch_radius_px
	for n in _loose(kind, mode):
		if n.has_meta(&"set_down_by") and n.get_meta(&"set_down_by") == c and c.position.distance_squared_to(n.global_position) <= own_d:
			own_d = c.position.distance_squared_to(n.global_position)
			own = n
	if own != null:
		return {"type": "loose", "node": own}
	var best: Node2D = null
	var best_d: float = INF
	for box in _boxes():
		if box.is_carried():
			continue
		var free: bool = (box.worst_index(kind) >= 0 and box.reserved_by(kind) == null) if mode == &"worst" else box.tool_free(kind)
		if free or box.reserved_by(kind) == c:
			var d: float = c.position.distance_squared_to(box.global_position)
			if d < best_d:
				best_d = d
				best = box
	if best != null:
		return {"type": "box", "node": best}
	var loose: Array = _loose(kind, mode)
	var nearest: Node2D = null
	best_d = INF
	for n in loose:
		var d2: float = c.position.distance_squared_to(n.global_position)
		if d2 < best_d:
			best_d = d2
			nearest = n
	if nearest != null:
		return {"type": "loose", "node": nearest}
	# (kept in a crate in the open: the starting crate)
	if CRATE_TOOLS.has(kind):
		for crate in c.get_tree().get_nodes_in_group("crates"):
			if crate.outdoor_stock and crate.count_of(kind) > 0 and (crate.claimed_by == null or not is_instance_valid(crate.claimed_by) or crate.claimed_by == c):
				return {"type": "crate", "node": crate}
	return {"type": "none", "node": null}

# What a colonist fetches from the open-air crate when no toolbox and nothing lying about has one.
const CRATE_TOOLS: Array[StringName] = [&"bucket", &"seed_bag"]

# Why there is none: "No axe available." / "The axe is in your hands." / "The toolbox is being carried."
func why_none(kind: StringName) -> String:
	var tool_name: String = String(kind).replace("_", " ")
	var player: Node = c.get_tree().get_first_node_in_group("player")
	if player != null and player.held_tool == kind:
		return "The %s is in your hands." % tool_name
	for box in _boxes():
		if box.is_carried() and box.kinds().has(kind):
			return "The toolbox is being carried."
	for box in _boxes():
		var other: Node = box.reserved_by(kind)
		if other != null and other != c:
			return "The %s is reserved by %s." % [tool_name, other.display_name]
	# (there are some, but every one is worn: the Smith has to mend one first)
	for box in _boxes():
		if box.only_worn(kind):
			return "No usable %s" % tool_name
	if not _boxes().is_empty():
		return "No %s in the toolbox." % tool_name
	return "No %s available." % tool_name

# A tool he was refused earlier is to be had now (the box got it back, I put it down): the order AI then lets a job that does not need it make room
# for the one that does (not while he drags a log or carries something).
func unblocked_now() -> bool:
	var any: bool = false
	for kind in _blocked.keys():
		if source_for(kind)["type"] != "none":
			_blocked.erase(kind)
			any = true
	return any

func has_source(kind: StringName) -> bool:
	return held == kind or source_for(kind)["type"] != "none"

# --- Starting a job that needs a tool ---------------------------------------------------------------------------------------------

# May a job needing `kind` (a tool, "" for none) start now? With none to be had it says why (once) and the answer is no.
func can_start(kind: StringName) -> bool:
	if kind == &"" or not enabled() or held == kind or _res.get("kind", &"") == kind:
		return true
	if source_for(kind)["type"] != "none":
		_blocked.erase(kind)
		return true
	var text: String = why_none(kind)
	var first: bool = not _blocked.has(kind) or _blocked[kind] != text
	_blocked[kind] = text
	# (The message is said once; the hover line keeps it for as long as he cannot start.)
	ai.fail("tool_" + String(kind), text, first)
	ai.fail_until = Time.get_ticks_msec() / 1000.0 + cfg().tool_recheck_seconds + 2.0
	return false

# One step of getting the tool for the job `who` (a work job, or the order AI for an Assist copy): 1 = he holds it, 0 = on his way,
# -1 = it cannot be had (said). `who` needs walk(point, delta) -> bool, `unreachable` and new_target().
func ensure(who, kind: StringName, delta: float, mode: StringName = &"best") -> int:
	if kind == &"" or not enabled():
		return 1
	if held == kind:
		touch()
		return 1
	if held != &"":
		# another tool in his hands: it goes back first (the return job runs, then this job is picked again)
		force_return = true
		recall_after_strikes = -1
		return -2
	if _taking < 0.0 and hands.is_holding():
		# an item (a plank, the saw blade) or a log in his hands: it is put down first, then the tool is taken (one thing at a time)
		if ai.free_hands(who, delta) != 1:
			return 0
	# the taking (a short action at the open toolbox)
	if _taking >= 0.0:
		ai.working = true
		c.pose_idle()
		_taking -= delta
		if _taking > 0.0:
			return 0
		_taking = -1.0
		var box: Node2D = _res.get("node")
		if _res.get("type", "") == "crate":
			var got_it: bool = false
			if box != null and is_instance_valid(box) and hands.is_empty() and box.count_of(kind) > 0:
				var amount: int = 0
				var wear: int = -1
				if kind == &"seed_bag":
					amount = maxi(0, box.take_bag())
				else:
					var taken: Dictionary = box.take_stock(kind)
					amount = int(taken.get("state", {}).get("amount", 0))
					wear = int(taken.get("state", {}).get("dur", -1))
				hands.pick_up(kind, 1, true, wear)
				hands.amount = amount
				source_box = null
				got_it = true
			if box != null and is_instance_valid(box):
				box.release_claim(c)
			_res = {}
			touch()
			return 1 if got_it else 0
		if box != null and is_instance_valid(box) and hands.is_empty() and box.take_reserved(kind, c, _res.get("mode", &"best")):
			hands.pick_up(kind, 1, true, box.last_durability)
			# (a seed bag keeps its seeds, a bucket its water)
			hands.amount = box.last_amount
			source_box = box
			_res = {}
			touch()
			return 1
		_res = {}
		return 0
	# reserve
	if _res.is_empty() or _res.get("kind", &"") != kind:
		# (a reservation for another tool that was never used is let go first: the box must not stay "reserved by Friend")
		if not _res.is_empty():
			release_reservation()
		var src: Dictionary = source_for(kind, mode)
		if src["type"] == "none":
			ai.fail("tool_" + String(kind), why_none(kind))
			return -1
		if src["type"] == "box":
			if not src["node"].reserve_tool(kind, c, mode):
				return 0
		elif src["type"] == "crate":
			if not src["node"].try_claim(c):
				return 0
		else:
			src["node"].set_meta(&"tool_reserved_by", c)
		_res = {"kind": kind, "type": src["type"], "node": src["node"], "mode": mode}
		who.new_target()
	# the reservation still stands?
	var node: Node2D = _res["node"]
	if node == null or not is_instance_valid(node) or node.is_queued_for_deletion():
		_res = {}
		return 0
	if _res["type"] == "box":
		if node.is_carried() or node.reserved_by(kind) != c:
			_res = {}
			return 0
	elif _res["type"] == "crate":
		if node.claimed_by != c or node.count_of(kind) <= 0:
			node.release_claim(c)
			_res = {}
			return 0
	elif (node.get_meta(&"tool_reserved_by") if node.has_meta(&"tool_reserved_by") else null) != c:
		_res = {}
		return 0
	var stop: Vector2 = node.interact_point() if _res["type"] == "box" else (node.use_spot() if _res["type"] == "crate" else node.global_position)
	if who.walk(stop.round(), delta):
		if _res["type"] == "crate":
			_taking = cfg().tool_take_seconds
			node.open_lid()
			return 0
		if _res["type"] == "box":
			_taking = cfg().tool_take_seconds
			node.flash_open(cfg().tool_take_seconds)
			return 0
		# a loose tool: picked up (it is his now)
		var loose_amount: int = node.amount() if node.has_method("amount") else 1
		var loose_dur: int = int(node.durability) if "durability" in node else -1
		node.remove_from_group(LOOSE_GROUPS[kind] if LOOSE_GROUPS.has(kind) else "ground_items")
		node.remove_from_group("ground_items")
		node.queue_free()
		AudioManager.play("pickup", c.position)
		hands.pick_up(kind, 1, true, loose_dur)
		hands.amount = loose_amount
		source_box = null
		_res = {}
		touch()
		return 1
	if who.unreachable:
		release_reservation()
		return -1
	return 0

# A reserved tool he is not going to take after all.
func release_reservation() -> void:
	if not _res.is_empty():
		var node = _res.get("node")
		if node != null and is_instance_valid(node):
			if _res["type"] == "box":
				node.release_tool(_res["kind"], c)
			elif _res["type"] == "crate":
				node.release_claim(c)
			elif (node.get_meta(&"tool_reserved_by") if node.has_meta(&"tool_reserved_by") else null) == c:
				node.set_meta(&"tool_reserved_by", null)
	_res = {}
	_taking = -1.0

# --- Holding, using, giving back --------------------------------------------------------------------------------------------------

# For tests: whatever is in his hands is replaced by this tool.
func debug_hold(kind: StringName, dur: int = -1) -> void:
	hands.clear()
	hands.pick_up(kind, 1, true, dur)

# --- Wear ---------------------------------------------------------------------------------------------------------------------------------------

# "Axe 63%": what he holds, with its condition (the plain name for a thing that does not wear).
func held_label() -> String:
	if held == &"":
		return ""
	var base: String = Items.name_of(held) if Items.is_item(held) else ToolWear.capital(held)
	return ToolWear.label(held, base, hands.durability)

# The condition of what he holds (-1 for a thing that does not wear).
func held_durability() -> int:
	return ToolWear.norm(held, hands.durability) if held != &"" else -1

# How many times each kind of tool has told him it needs repair (for the self-check).
var worn_said: Dictionary = {}

# One ACTION TICK of work with what he holds: if the action wears the tool in his hands, it loses one unit. At the repair line (15 %) he is finished for the action in
# hand and the tool goes back ("Axe needs repair", said once per tool); at 0 it cannot be used any more ("The axe is worn out", once). Wear changes nothing else.
func wear(action: StringName) -> void:
	# (the pickaxe wears per finished quarry charge, see wear_charge: not per swing)
	if action == &"quarry" or action == &"mining":
		return
	wear_by(action, 1)

# A finished quarry charge: the pickaxe in his hands loses quarry_wear units (the charge in hand is always finished: at the repair line he is put back after it, see QuarryJob).
func wear_charge() -> void:
	wear_by(&"quarry", ToolWear.quarry_wear())

func wear_by(action: StringName, ticks: int) -> void:
	var kind: StringName = ToolWear.tool_of_action(action)
	if kind == &"" or held != kind or not hands.as_tool or not ToolWear.tracks(kind):
		return
	var before: int = ToolWear.norm(kind, hands.durability)
	hands.durability = ToolWear.worn(kind, hands.durability, ticks)
	if ToolWear.is_worn_out(kind, hands.durability):
		say_worn_out(kind)
	if ToolWear.needs_repair(kind, hands.durability) and not ToolWear.needs_repair(kind, before):
		# (said once, when it crosses the line: on the HUD and on his hover line for a while)
		worn_said[kind] = int(worn_said.get(kind, 0)) + 1
		ai.report("%s needs repair" % ToolWear.capital(kind))
		force_return = true
		recall_after_strikes = -1
		return_gave_up = false

# May he use what he holds for this action? (No for a tool at 0 %: it says so, once.)
func can_use(action: StringName) -> bool:
	var kind: StringName = ToolWear.tool_of_action(action)
	if kind == &"" or held != kind or not ToolWear.tracks(kind):
		return true
	if ToolWear.is_worn_out(kind, hands.durability):
		say_worn_out(kind)
		return false
	return true

func say_worn_out(kind: StringName) -> void:
	ai.fail("worn_out_" + String(kind), "The %s is worn out" % ToolWear.plain_name(kind))
	force_return = true
	recall_after_strikes = -1

func reserving() -> bool:
	return not _res.is_empty()

# What goes into a box with the held thing: the seeds of a bag, the scoops of a bucket (nothing for a tool).
func _box_amount() -> int:
	return hands.amount if held == &"seed_bag" or held == &"bucket" else 0

func holding() -> bool:
	return held != &""

# A job just used the tool.
func touch() -> void:
	idle = 0.0

# Every frame (whatever he is doing): how long since the tool was used. A return that never gets done gives up after a while: the tool STAYS in his hands
# ("Hands full", said once); it is never put on the ground because of a timer. Only time he is really at it AND getting nowhere counts (put_away ran last frame
# and he did not move): not while he eats, sleeps, talks or is held by a panel, and not on a long, slow walk to the box (a tired colonist crossing the map).
const RETURN_GIVE_UP_SECONDS: float = 40.0
const RETURN_MIN_SPEED: float = 4.0
var _force_time: float = 0.0
var _putting_away: bool = false
var _pos_prev: Vector2 = Vector2.ZERO

var _res_idle: float = 0.0

func tick_idle(delta: float) -> void:
	var moved: bool = c.position.distance_to(_pos_prev) > RETURN_MIN_SPEED * delta
	_pos_prev = c.position
	# a reservation with no job behind it (the job was dropped or the role changed while he was on his way): let go after a moment
	# (also one he was in the middle of taking: with no job left nothing is going to finish the taking)
	if not _res.is_empty() and ai.work_job == null and ai.job.is_empty() and ai.assist_cook == null:
		_res_idle += delta
		if _res_idle > 3.0:
			release_reservation()
			_res_idle = 0.0
	else:
		_res_idle = 0.0
	if held != &"":
		idle += delta
		if force_return:
			if moved:
				_force_time = 0.0
			elif _putting_away:
				_force_time += delta
			if _force_time > RETURN_GIVE_UP_SECONDS and not return_gave_up:
				return_gave_up = true
				force_return = false
				_force_time = 0.0
				ai.fail("hands_full", "Hands full")
		else:
			_force_time = 0.0
	else:
		_force_time = 0.0
	_putting_away = false

# The tools his roles and tasks can use at all (what he would keep for): empty when his stance pauses the work.
func needed_tools() -> Array:
	var out: Array = []
	if not ai.work_allowed():
		return out
	var orders = c.orders
	var jobs: Array = []
	for role in orders.roles:
		match role:
			&"lumberjack":
				jobs.append(&"chop")
			&"builder":
				jobs.append(&"hammer")
				jobs.append(&"dig")
				jobs.append(&"mining")
				# (he quarries by himself when a blueprint needs large stones and there are none)
				jobs.append(&"quarry")
			&"miner":
				jobs.append(&"mining")
			&"cook":
				# (the fire starter and the bucket: the other things he moves are carried, not tools)
				for cook_item in [&"fire_starter", &"bucket"]:
					if not out.has(cook_item):
						out.append(cook_item)
			&"farmer":
				# (his four items: the hoe, the sickle, the seed bag and the bucket; the last two are no tools of the table but are fetched, held and returned the same way)
				for farm_item in [&"hoe", &"sickle", &"seed_bag", &"bucket"]:
					if not out.has(farm_item):
						out.append(farm_item)
	var tasks: Array = orders.tasks.duplicate()
	# (the shared marks, "Anyone": a free colonist may take them, so he keeps the tool for them too)
	if c.colony != null and c.colony.anyone != null and orders.stance == c.Orders.Stance.FREE:
		tasks.append_array(c.colony.anyone.orders.tasks)
	for task in tasks:
		match task["type"]:
			&"chop":
				jobs.append(&"chop")
			&"build":
				jobs.append(&"hammer")
				jobs.append(&"dig")
				jobs.append(&"mining")
			&"quarry":
				jobs.append(&"quarry")
			&"dig":
				jobs.append(&"mining")
	for j in jobs:
		var t: StringName = ToolConfig.tool_for(j)
		if t != &"" and not out.has(t):
			out.append(t)
	# (a worn tool the Smith is carrying to the Forge)
	if repair_hold != &"" and not out.has(repair_hold):
		out.append(repair_hold)
	return out

# Should he go and put it back now?
func wants_return() -> bool:
	if held == &"" or return_gave_up:
		return false
	if force_return:
		# a recall waits for the swing in hand to finish
		return recall_after_strikes < 0 or not ai.working or ai.strikes > recall_after_strikes
	if idle >= cfg().tool_return_idle_seconds:
		return true
	# stances that do not use it: Follow, Stay, Free (Assist keeps it while the work he assists with needs it, the idle time decides)
	if c.orders.stance != c.Orders.Stance.ASSIST and not needed_tools().has(held):
		return true
	return false

# The player asks for it back (the greyed row in the toolbox panel).
func recall() -> void:
	if held != &"":
		return_gave_up = false
		_force_time = 0.0
		force_return = true
		recall_after_strikes = ai.strikes

# About to sleep: it must go back first (unless it cannot).
func must_return_first() -> bool:
	return held != &"" and not return_gave_up and source_for_return() != null

func source_for_return() -> Node2D:
	var boxes: Array = _boxes().filter(func(b) -> bool: return not b.is_carried())
	if boxes.is_empty():
		return null
	return boxes[0]

# The box he puts it in: the one it came from, else the nearest with room (null: none has room).
func return_box() -> Node2D:
	if source_box != null and is_instance_valid(source_box) and not source_box.is_carried() and source_box.has_room(held):
		return source_box
	var best: Node2D = null
	var best_d: float = INF
	for box in _boxes():
		if box.is_carried() or not box.has_room(held):
			continue
		var d: float = c.position.distance_squared_to(box.global_position)
		if d < best_d:
			best_d = d
			best = box
	return best

# One step of putting the held tool away, for the job `who` (a work job: it needs walk(), unreachable and new_target()): the box it came from, else
# the nearest with room, else beside the nearest box, else where he stands. True once his hands are free of it. (The return job and the jobs that need
# both hands, such as dragging a log, use this one routine.)
var _pa_box: Node2D = null
var _pa_acting: float = -1.0

func put_away(who, delta: float) -> bool:
	if held == &"":
		_pa_box = null
		_pa_acting = -1.0
		return true
	# (putting it away is handling it: the idle clock that sends a tool home must not run out on the way to the box, or the job in hand is dropped)
	touch()
	_putting_away = true
	if _pa_acting >= 0.0:
		ai.working = false
		_pa_acting -= delta
		if _pa_acting > 0.0:
			return false
		_pa_acting = -1.0
		var box: Node2D = _pa_box
		_pa_box = null
		if box != null and is_instance_valid(box) and box.return_tool(held, c, _box_amount(), hands.durability):
			finish_return()
			return true
		# the box filled up (or went): beside it instead
		return drop(box.global_position if box != null and is_instance_valid(box) else Vector2.INF)
	if _pa_box == null or not is_instance_valid(_pa_box) or _pa_box.is_carried() or not _pa_box.has_room(held):
		_pa_box = return_box()
		who.new_target()
		if _pa_box == null:
			# no box has room (or there is none): beside the nearest box, else where he stands
			var near: Node2D = null
			var near_d: float = INF
			for b in _boxes():
				if not b.is_carried() and c.position.distance_squared_to(b.global_position) < near_d:
					near_d = c.position.distance_squared_to(b.global_position)
					near = b
			if near == null:
				return drop()
			if who.walk(near.global_position + Vector2(0, 18), delta):
				return drop(near.global_position)
			if who.unreachable:
				return drop()
			return false
	if who.walk(_pa_box.interact_point().round(), delta):
		_pa_acting = cfg().tool_take_seconds
		_pa_box.flash_open(_pa_acting)
	elif who.unreachable:
		_pa_box = null
		return drop()
	return false

# The tool is back in a box (or has been put down): he holds nothing.
func finish_return() -> void:
	# (the torches the Miner took along and did not set go back with the pickaxe)
	if held == &"pickaxe" and ai.pocket_torches > 0:
		ai._return_pocket_torches()
	# (a box that still lists it as lent forgets that, wherever it came back to)
	if held != &"" and source_box != null and is_instance_valid(source_box):
		source_box.forget_borrowed(held, c)
	if hands.as_tool:
		hands.clear()
	source_box = null
	force_return = false
	recall_after_strikes = -1
	return_gave_up = false
	idle = 0.0
	repair_hold = &""

# Puts it down where he stands, or beside `near_box` (find_free_ground_near): a loose tool that anyone can find again. With no free ground anywhere near it
# stays in his hands ("Hands full", said once; false) unless `force` (dead, collapsed: it is dropped on the spot).
func drop(near: Vector2 = Vector2.INF, force: bool = false, for_load: bool = false) -> bool:
	if held == &"":
		return true
	var at: Vector2 = c.position if near == Vector2.INF else near
	# (a tool is never left in the mine: it lies in front of the doorway)
	if MineInterior.at_point(at) != null:
		var entrance: Node = c.get_tree().get_first_node_in_group("mine_entrances")
		if entrance != null:
			at = entrance.door_position() + Vector2(0.0, 16.0)
	var spot: Vector2 = GroundPlacement.find_free_ground_near(c.get_tree(), at, Vector2(14, 10))
	if spot == Vector2.INF:
		if not force:
			ai.fail("hands_full", "Hands full")
			return false
		spot = at.round()
	var parent: Node = c.get_parent()
	var lying: Node = null
	if LOOSE_GROUPS.has(held):
		lying = PlankPiles.spawn_tool(held, parent, spot, hands.durability)
	elif Items.is_item(held):
		lying = Items.spawn(held, parent, spot, hands.amount if held == &"seed_bag" or held == &"bucket" else 0, hands.durability)
	if for_load and lying != null:
		lying.set_meta(&"set_down_by", c)
	if source_box != null and is_instance_valid(source_box):
		source_box.forget_borrowed(held, c)
	finish_return()
	return true

# A HEAVY load is coming into his hands (a large stone, a log, a plank, the toolbox): the tool goes onto free ground beside him, as an ordinary loose thing anyone may take; his
# reservation and the toolbox's loan go. It is remembered as his, so that he can come back for it from further off than he would look for another. False when there is no free
# ground ("Hands full").
func set_down() -> bool:
	release_reservation()
	_pa_box = null
	_pa_acting = -1.0
	if held == &"":
		return true
	return drop(Vector2.INF, false, true)

# Dropped where he stands because something took him out of the world (death, a task given up): said loudly, with the reason.
func drop_here(why: String = "no reason given") -> void:
	release_reservation()
	if held != &"":
		print("ITEM DROPPED: %s dropped the %s at (%d, %d): %s" % [c.display_name, held, c.position.x, c.position.y, why])
	drop(Vector2.INF, true)

# The tool goes back at once (the toolbox is about to be lifted with the player): into the box it came from, else the nearest with room, else onto the
# ground at his feet. (The walk to the box is skipped: he drops everything to help carry.)
func return_instantly() -> void:
	if held == &"":
		return
	release_reservation()
	var box: Node2D = return_box()
	if box != null and box.return_tool(held, c, _box_amount(), hands.durability):
		finish_return()
		return
	# (no box with room: beside his house, never where he stands)
	drop(ai.near_house_spot(), true)

# Everything the order AI lets go of when a job ends (a reservation not yet used); what he holds stays until it goes back.
func release_all() -> void:
	release_reservation()
