extends RefCounted

# THE SMITH'S WORK (the "Smith" role, and Assist copying the player at the forge). He keeps the tools mended and the Forge's make-queue worked:
#
#   REPAIR: he scans the toolboxes (and loose tools nearby) for a tool below ToolConfig.smith_fraction (50 %), takes the WORST first (ColonistTools.ensure(..., &"worst")), carries
#     it to the Forge, mends it there (the Forge takes 1 iron ingot and 2 branches from the crates and stacks near it) and puts it back in the box (the usual return job, as the
#     role does not use that tool). If everything is above 50 % he waits with "Nothing to repair" (once). With no ingot he says "No iron" (no branches: "No fuel") once and
#     skips repairing for 30 seconds.
#   SMELT: when the colony holds fewer than ToolConfig.ingot_target ingots (the crates and the ingots lying about) and the crates and stacks by the Forge hold ore and fuel for a smelt,
#     he smelts iron ore into an ingot (the Forge takes the ore and the fuel itself, as for a repair; the ingot lies beside it and the Hauler stores it) BEFORE mending anything that is
#     above smith_urgent_fraction (25 %); a tool under it is mended first. Status line "Smelting ore". A smelt with something missing says so once and is left alone for a while.
#   QUEUE: the list set in the Forge panel ({tool, count}): he starts one item, the Forge makes it by itself in make_time seconds (the materials are taken when it starts; it
#     goes into a toolbox at 100 %). The panel's toggle says which comes first: "Repairs first" (default) or "Queue first".
#   One user at a time at the Forge (its claim); one held item (the worn tool is the one thing in his hands); location-aware as the other jobs (the Forge is outdoors);
#   sleeping and eating interrupt him as everything else does (a repair starts over, a make carries on by itself). Efficiency is the same rule as the other roles
#   (energy, hunger, friend_work_efficiency, and 1.15 for a settler whose background is Smith).
#   ANIMATION: the shared "smith" work (CharacterAnimator): the Smith art when it is in the frames, else the hammer's picture and one warning.

const WorkJobs = preload("res://scripts/work_jobs.gd")

const SKIP_SECONDS: float = 30.0
const KEY_REPAIR: StringName = &"smith_repair"
const KEY_MAKE: StringName = &"smith_make"
const KEY_SMELT: StringName = &"smith_smelt"

static func _now() -> float:
	return Time.get_ticks_msec() / 1000.0

static func skipped(ai, key) -> bool:
	return float(ai.farm_skip.get(key, 0.0)) > _now()

static func skip_for(ai, key, seconds: float = SKIP_SECONDS) -> void:
	ai.farm_skip[key] = _now() + seconds

# The forge he may use now: nobody else holds it and it is not busy (the nearest one).
static func free_forge(colonist) -> Node2D:
	var best: Node2D = null
	var best_d: float = INF
	for f in colonist.get_tree().get_nodes_in_group("forges"):
		if f.is_queued_for_deletion() or f.is_busy():
			continue
		if f.claimed_by != null and is_instance_valid(f.claimed_by) and f.claimed_by != colonist:
			continue
		var d: float = colonist.position.distance_squared_to(f.global_position)
		if d < best_d:
			best_d = d
			best = f
	return best

# The most worn tool he would mend: {"kind": tool, "fraction": 0..1} of the toolboxes (and the loose tools within his fetch radius), {} when everything is above the line.
static func worst_tool(colonist) -> Dictionary:
	var best: Dictionary = {}
	var tools = colonist.order_ai.tools
	for kind in ToolWear.cfg().max_durability.keys():
		if not ToolWear.tracks(kind):
			continue
		for box in colonist.get_tree().get_nodes_in_group("toolboxes"):
			if box.is_carried():
				continue
			var idx: int = box.worst_index(kind)
			if idx < 0:
				continue
			var holder = box.reserved_by(kind)
			if holder != null and holder != colonist:
				continue
			var f: float = ToolWear.fraction(kind, int(box.contents[idx]["dur"]))
			if best.is_empty() or f < float(best["fraction"]):
				best = {"kind": kind, "fraction": f}
		for n in tools._loose(kind, &"worst"):
			var lf: float = ToolWear.fraction(kind, int(n.durability) if "durability" in n else -1)
			if best.is_empty() or lf < float(best["fraction"]):
				best = {"kind": kind, "fraction": lf}
	return best

# The ingots the colony holds: in the crates and lying about (what is in the Forge's own hands or a toolbox is not counted: nothing else keeps ingots).
static func ingot_stock(colonist) -> int:
	var tree: SceneTree = colonist.get_tree()
	var n: int = 0
	for crate in tree.get_nodes_in_group("crates"):
		n += int(crate.count_of(&"iron_ingot"))
	for it in SpatialIndex.items(tree, [&"iron_ingot"]):
		if it.kind == &"iron_ingot" and not it.is_queued_for_deletion():
			n += 1
	return n

# Is a smelt wanted and possible now: fewer ingots than the target and the ore and the fuel are there?
static func smelt_wanted(colonist, forge: Node2D) -> bool:
	return ingot_stock(colonist) < int(ToolWear.cfg().ingot_target) and forge.smelt_block() == ""

# What the Smith does next (claimed and ready), or null: the repairs and the queue in the order the Forge's toggle says.
static func pick(colonist) -> RefCounted:
	var ai = colonist.order_ai
	var tree: SceneTree = colonist.get_tree()
	if tree.get_nodes_in_group("forges").is_empty():
		ai.fail("smith_no_forge", "No forge")
		return null
	var forge: Node2D = free_forge(colonist)
	if forge == null:
		# (somebody is at it: he waits his turn, saying nothing)
		return null
	var steps: Array = [&"queue", &"repair"] if forge.queue_first else [&"repair", &"queue"]
	# the smelting comes before every repair of a tool above the urgent line; one under it is mended first
	var worst: Dictionary = worst_tool(colonist)
	var urgent: bool = not worst.is_empty() and float(worst["fraction"]) < float(ToolWear.cfg().smith_urgent_fraction)
	if not urgent and not skipped(ai, KEY_SMELT) and smelt_wanted(colonist, forge):
		var sj: SmeltJob = SmeltJob.new()
		sj.setup(colonist, {}, &"smith")
		sj.init_job(forge)
		if sj.claim(colonist):
			return sj
	for step in steps:
		var j = _try(colonist, forge, step)
		if j != null:
			return j
	if worst_tool(colonist).is_empty() and forge.queue.is_empty():
		ai.fail("smith_idle", "Nothing to repair")
	return null

static func _try(colonist, forge: Node2D, step: StringName) -> RefCounted:
	var ai = colonist.order_ai
	if step == &"repair":
		if skipped(ai, KEY_REPAIR):
			return null
		var target: Dictionary = worst_tool(colonist)
		if target.is_empty():
			return null
		var block: String = forge.repair_block()
		if block != "":
			# (no iron / no fuel: said once, and he leaves repairing alone for a while)
			ai.fail("smith_" + block.to_lower().replace(" ", "_"), block)
			skip_for(ai, KEY_REPAIR)
			return null
		# his tool in hand that is not the one: it goes back first
		var job: RepairJob = RepairJob.new()
		job.setup(colonist, {}, &"smith")
		job.init_job(forge, target["kind"])
		return job if job.claim(colonist) else null
	if forge.queue.is_empty() or skipped(ai, KEY_MAKE):
		return null
	var idx: int = forge.queue_next()
	if idx < 0:
		# (the first entry cannot be made now: what is missing is said once, and the queue is left alone for a while)
		var kind: StringName = forge.queue[0]["kind"]
		var text: String = forge.make_block(kind)
		ai.fail("smith_make_short", "No iron" if text.contains("iron") else text)
		skip_for(ai, KEY_MAKE)
		return null
	var mj: MakeJob = MakeJob.new()
	mj.setup(colonist, {}, &"smith")
	mj.init_job(forge, forge.queue[idx]["kind"])
	return mj if mj.claim(colonist) else null

# --- Mending one tool ----------------------------------------------------------------------------------------------------------------------

class RepairJob extends WorkJobs.WorkJob:
	var forge: Node2D = null
	var kind: StringName = &""

	func init_job(f: Node2D, k: StringName) -> RepairJob:
		forge = f
		kind = k
		target = f
		return self

	func claim(colonist) -> bool:
		if forge == null or not is_instance_valid(forge) or not forge.try_claim(colonist):
			return false
		claimed_by = colonist
		phase = "fetch"
		# (the worn tool in his hands is what he came for: it is not sent back as "not needed" on the way)
		ai.tools.repair_hold = kind
		new_target()
		return true

	func describe() -> String:
		var name_text: String = ToolWear.plain_name(kind)
		return "Fetching the %s to mend" % name_text if phase == "fetch" else ("Repairing the %s" % name_text)

	func primary_tool() -> StringName:
		return kind

	func release() -> void:
		if forge != null and is_instance_valid(forge):
			forge.release_claim(c)
		if ai != null and ai.tools != null:
			ai.tools.repair_hold = &""
		super.release()

	func execute(_colonist, delta: float) -> bool:
		if forge == null or not is_instance_valid(forge) or forge.is_queued_for_deletion():
			return true
		if ai.tools.holding():
			ai.tools.touch()
		match phase:
			"fetch":
				# (already holding a worn one of this kind: the one he fetched)
				if ai.tools.held == kind:
					phase = "walk"
					new_target()
					return false
				var tk: int = ai.tools.ensure(self, kind, delta, &"worst")
				if tk == 0:
					return false
				if tk == -2:
					# (another tool in his hands goes back first; the job is picked again)
					return true
				if tk < 0:
					_skip_step(&"smith_repair")
					failed = true
					return true
				phase = "walk"
				new_target()
				return false
			"walk":
				if walk(forge.use_spot().round(), delta):
					phase = "work"
					face(forge.global_position)
				elif unreachable:
					ai.fail("smith_unreachable", "Cannot reach the forge")
					_skip_step(&"smith_repair")
					failed = true
					return true
				return false
			"work":
				face(forge.global_position)
				# (mended: the forge has set it to 100 %, and the usual return job puts it back)
				if not forge.can_repair_held(c):
					ai.report("Mended the %s." % ToolWear.plain_name(kind))
					return true
				var eff: float = c.rest.efficiency() * c.colony.friend_work_efficiency * c.role_multiplier(role)
				var msg: String = forge.press_repair(c, eff)
				if msg != "":
					ai.fail("smith_" + msg.to_lower().replace(" ", "_"), msg)
					_skip_step(&"smith_repair")
					failed = true
					return true
				# (the Smith's picture; the Forge keeps the time)
				swing(delta, &"smith")
				return false
		return true

	func _skip_step(key: StringName) -> void:
		var lib = load("res://scripts/smith_jobs.gd")
		lib.skip_for(ai, key)

# --- Smelting one ingot ----------------------------------------------------------------------------------------------------------------------------

class SmeltJob extends WorkJobs.WorkJob:
	var forge: Node2D = null
	var _started: bool = false

	func init_job(f: Node2D) -> SmeltJob:
		forge = f
		target = f
		return self

	func claim(colonist) -> bool:
		if forge == null or not is_instance_valid(forge) or not forge.try_claim(colonist):
			return false
		claimed_by = colonist
		phase = "walk"
		new_target()
		return true

	func describe() -> String:
		return "Smelting ore"

	func release() -> void:
		if forge != null and is_instance_valid(forge):
			forge.release_claim(c)
		super.release()

	func execute(_colonist, delta: float) -> bool:
		if forge == null or not is_instance_valid(forge) or forge.is_queued_for_deletion():
			return true
		match phase:
			"walk":
				if walk(forge.use_spot().round(), delta):
					phase = "start"
					face(forge.global_position)
				elif unreachable:
					ai.fail("smith_unreachable", "Cannot reach the forge")
					load("res://scripts/smith_jobs.gd").skip_for(ai, &"smith_smelt")
					failed = true
					return true
				return false
			"start":
				var eff: float = c.rest.efficiency() * c.colony.friend_work_efficiency * c.role_multiplier(role)
				var msg: String = forge.start_smelt(c, eff, 1)
				if msg != "":
					# (what is missing is said once, and he leaves smelting alone for a while)
					if msg != " ":
						ai.fail("smith_smelt_short", msg)
					load("res://scripts/smith_jobs.gd").skip_for(ai, &"smith_smelt")
					failed = true
					return true
				_started = true
				phase = "work"
				return false
			"work":
				face(forge.global_position)
				# (it runs by itself; he stands at the anvil until it is done: the hammer's picture until a smelting one is drawn, no tool wears)
				if not forge.is_busy():
					return true
				swing(delta, &"smelt")
				return false
		return true

# --- Making one tool of the queue ------------------------------------------------------------------------------------------------------------

class MakeJob extends WorkJobs.WorkJob:
	var forge: Node2D = null
	var kind: StringName = &""
	var _started: bool = false

	func init_job(f: Node2D, k: StringName) -> MakeJob:
		forge = f
		kind = k
		target = f
		return self

	func claim(colonist) -> bool:
		if forge == null or not is_instance_valid(forge) or not forge.try_claim(colonist):
			return false
		claimed_by = colonist
		phase = "walk"
		new_target()
		return true

	func describe() -> String:
		return "Making a %s" % ToolWear.plain_name(kind)

	func release() -> void:
		if forge != null and is_instance_valid(forge):
			forge.release_claim(c)
		super.release()

	func execute(_colonist, delta: float) -> bool:
		if forge == null or not is_instance_valid(forge) or forge.is_queued_for_deletion():
			return true
		match phase:
			"walk":
				if walk(forge.use_spot().round(), delta):
					phase = "start"
					face(forge.global_position)
				elif unreachable:
					ai.fail("smith_unreachable", "Cannot reach the forge")
					load("res://scripts/smith_jobs.gd").skip_for(ai, &"smith_make")
					failed = true
					return true
				return false
			"start":
				var eff: float = c.rest.efficiency() * c.colony.friend_work_efficiency * c.role_multiplier(role)
				var at: int = -1
				for i in forge.queue.size():
					if forge.queue[i]["kind"] == kind:
						at = i
						break
				if at < 0:
					return true
				var msg: String = forge.start_make(kind, c, eff)
				if msg != "":
					ai.fail("smith_make_short", "No iron" if msg.contains("iron") else msg)
					load("res://scripts/smith_jobs.gd").skip_for(ai, &"smith_make")
					failed = true
					return true
				forge.queue_started(at)
				_started = true
				phase = "work"
				return false
			"work":
				face(forge.global_position)
				# (it runs by itself; he stands at the anvil until it is done)
				if not forge.is_busy():
					return true
				swing(delta, &"smith")
				return false
		return true
