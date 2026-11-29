extends Node

# THE BUG-BASH (debug only; it never runs in normal play). It plays the colonist systems by script at a high game speed, watches for everything that should never
# happen, and writes the first occurrence of each problem to res://tools/bugbash_log.txt and the console.
#
#   HOW TO RUN (it is a scene of its own, started from the command line; nothing in the game starts it):
#     godot --path . res://tools/bugbash.tscn                         (opens the game window and plays itself)
#     godot --headless --path . res://tools/bugbash.tscn              (no window; the same run)
#   Environment variables (all optional):
#     BB_SCENARIOS=1,2,3,4,5,6,7,8  which scenarios      BB_STATES=fresh,big    which start states
#     BB_ROLES=lumberjack,sawyer,builder,hauler,farmer,cook,smith   (scenario 1 only)
#     BB_WEAR=5        FAST WEAR: every action tick wears a tool by this many units (default 5, the game's own is 1), so tools reach the repair line and 0 within a run
#     BB_MINUTES=10    game minutes per run (a game minute = 60 clock seconds; a game day is 10 of them)
#     BB_SPEED=5       Engine.time_scale (how much faster than real time)       BB_SEED=1   the random seed
#     BB_LOG=res://tools/bugbash_log.txt    where the log goes                  BB_QUIT=1   quit at the end (default 1)
#     BB_MINERS=2      (scenario 11 only) one crew size instead of 1, 2, 3 and 4
#     BB_LANDED=1      the world is made as a game with the voyage makes it (a landing site, the player's ship at anchor, his rowboat beached, the player and the friend ashore: GameStart.landing_site / vessel_state), not at the old fixed spot; the bug-bash
#                      then runs. BB_PIER=1 (with BB_LANDED=1) also puts a FINISHED pier in the world (Pier.spawn: the ships dock at it); without it the ships anchor offshore.
#     BB_MINE=1        (with BB_LANDED=1) also spawns a FINISHED mine entrance on the first rocky mound (GameStart.spawn_finished_mine) for scenarios 9, 10 and 11: a landed world has no natural mine.
#     BB_FIXED_START=1 is the bug-bash's way: the game's voyage (voyage.gd: the ship, the anchor, the rowboat, run by the Shell) is skipped and the world starts at the old fixed spot. This scene makes the world itself,
#                      never through the Shell, so it has no intro; the line in _ready sets the variable anyway for anything that does start a Shell.
#     BB_NO_FEAR=1     THE DEFAULT HERE: nobody is Frightened on their first day (colonist_fear.gd), so every other scenario has its colonists at work from the start; scenario 12
#                      switches the fear on for itself. BB_NO_FEAR=0 switches it on for every scenario.
#     BB_TRACE=1       also logs every job start, every message and a 10-second heartbeat (for chasing a problem down)
#   A full pass is about 20 real minutes with 8 processes side by side (seeds 1 and 2 x fresh/big x [scenario 1] and [scenarios 2-7]; one process runs one log file:
#   give each its own BB_LOG). One run is BB_MINUTES game minutes at BB_SPEED, i.e. 2 real minutes for 10 minutes at the default speed.
#
# SCENARIOS: 1 each role alone with enough work for it, 2 the role changed at random every 20-40 s, 3 the stance changed at random while the scripted player works
# beside him, 4 forced hunger / tiredness / bedtime and the player's own sleep with the fade and the time skip, 5 interruptions (panels, blueprints, designations,
# targets deleted or blocked, the campfire / bed removed), 6 doors and buildings (jobs inside the house and storage, with and without carried things), 7 two-person things
# (pit saw, toolbox carry) with and without Assist.
# START STATES: "fresh" = the game's own start (the starting yard and toolbox, nothing built); "big" = a field, a house with a bed, a storage with a crate, a saw pit, a
# campfire with its stone, a grinding stone, a dough board, a table, a bucket and the creek.
#
# ALSO CHECKED (every scenario, once a second): the camera follows the active character (he is in view; inside a building the camera is on the room and no limit has clamped it
# away), a colonist who wants the docked ship has a way to its boarding point that never crosses the ocean, and a Farmer who has had sheaves in storage and no seed for more than a
# game day while cells wait to be sown.
# Water: no scoop ever comes from a salt cell, and nobody spends more than 90 s trying to fill a bucket.
# SCENARIO 8 (the ship): 6 to 8 colonists across several ships (a ship a day, short stays): random replies to the letters, shortages of beds, food and tools, 'Send home' orders
# and their cancelling, roles and stances of the settlers, the player sleeping and the clock jumping over arrivals, the letter panel opened and closed with Esc and the X.
# Its checks (they run in every scenario, once a second): a colonist missing from the registry or in it twice, a bed (house place) assigned twice or to nobody who lives there,
# a colonist who left the colony with something in his hands, a claim, a bed or a place in a house still his, a tool or item count that changes (all colonists' hands count), a
# ship stuck in one state, a letter that cannot be closed, a settler invisible, outside the map or frozen.
# CHECKS (once per frame or once per second; the first occurrence of each problem is printed once with the time, role, task, position and state; every occurrence is
# counted): invisible, stuck, items, claims, jobs, animation, needs, ui, errors. The end of the run prints one OK/FAIL line per category and a total.
# Also checked: a tool (or what he carried) put on the ground by a timeout (the game's "ITEM DROPPED ... N seconds" / "set down beside his house" prints), a reason on the
# hover line that belongs to a job he has left (ui), and, once per world, the placement rule at the map edge ("Too close to the edge." for every outdoor type).
# THE ISLAND: the map is an island in an ocean ring. Every scenario also checks: a colonist, the friend or a settler standing in the ocean, an item lying in the water, the ship
# not over the ocean, and (once per world) the coast rule: nothing is placed green in or within a cell of the ocean (the edge rule is the coast), the old map edges are still
# refused with a reason, and a place well inland is never refused as "edge" or "shore". The letter that opens when a ship docks stops the game: a scripted reader sends a
# reply or closes it with Esc after a second, and flags a game that moves while it is open, or stays stopped after it is closed.
# SCENARIO 13 (saving and loading): see the end of the file.
# TOOL WEAR, THE FORGE AND THE SMITH (every scenario has the fast wear on; the Smith is a role of scenario 1 and of the role switching; the "big" start has a Forge): with a Smith in
# the run, worn tools are made in the box (a few below 50 %), iron and branches lie by the forge and he mends them; with nobody to mend, the scripted player makes the worn tools
# good again every 25 s (as if at the forge by hand). Checked every second: a tool lost or duplicated (the counts above), a tool that got more durable with no repair, making or
# mending to explain it, an iron ingot count that changes without a job explaining it (the forge's use, a ship's supplies, the bug-bash's own), a colonist stuck with only worn
# tools ('No usable ...' for 150 s), and a Smith loop with no progress (the Smith first on his list, a worn tool, iron and fuel and a free forge, and no repair for 150 s).
# LOOSE TOOLS: a tool lying on the ground (set down by the player's pickup rule, dropped, left by a job) for more than a game day while a Hauler is at work (the friend or a settler has the
# Hauler role) and a toolbox has room for it is a problem (the Hauler returns stray tools when he has nothing else to carry); a tool lost or duplicated is the older count check.
# SCENARIO 9 (the mine): the scripted player goes down the mine entrance (the real door transition), digs in random directions with the (lent) pickaxe, builds torches, picks up the ore he
# digs out, walks out, sleeps through a night, and does it again, for the 10 game minutes; the friend works outside (Lumberjack and Hauler). Checked every second (in every scenario
# where he is underground): the player in rock (his feet on a non-floor cell), a floor region that cannot be reached from the corridor, the ore items in the world against the ore dug
# out of the cells (lost or duplicated), the camera not following him underground (outside the mine's bounds), a hover text from the outdoor world (or the sea) while he is down there,
# and a sleep taken underground.
# THE DARK (scenario 9, and checked in every scenario): the mine is pitch black except torches (placed ones, and the one in the hands), the daylight at the entrance (by the walking distance) and
# the cells remembered at memory_brightness; the scripted player places torches (half of them as the torch ITEMS from the toolbox, E on the floor or a wall; half as the old blueprints), takes
# placed torches off again and moves them, lights the rock he is about to dig (a torch beside the dig) and walks back to the entrance in the dark; checked every second while he is
# underground: the player LOST in the mine (the next step of the way back to the entrance is not a cell he has seen: no path back is visible, said after 3 s, with memory switched on), a
# lit cell that is not remembered, a mask rebuild that takes too long, the player left dark or above the darkness outdoors; and in every scenario a colonist FROZEN by the idle notice for
# more than 15 s, or frozen while he has a job; and a PANEL THAT CANNOT BE CLOSED (the colonist list opened now and then, closed by a click outside and by Esc).
# SCENARIO 10 (the iron chain, clay and tier 2), run TWICE per start state: "S10-locked" (star_mining locked: the game as the player first meets it) and "S10-unlocked" (star_mining
# unlocked). Every scenario starts locked; this one sets the state by Unlocks.lock / unlock. The scripted player digs clay with the (lent) shovel, carries it to a crate, and (unlocked) builds a
# bloomery (6 clay, 6 flat stones) and a charcoal burn (4 flat stones), loads the burn with 9 branches, lights it with the fire starter, sleeps through part of the burn (the sleep skip), collects
# 6 charcoal, loads the bloomery with 4 ore and 2 charcoal, lights it, collects 3 blooms, forges them at the Forge (a toolbox hammer, 1 charcoal each) and, when the lining is spent, carries 3 clay in
# to reline it; the ships come and go meanwhile. Locked, it digs clay, sleeps, opens the build menu and the Forge panel now and then and tries to choose a hidden building.
# Checked every second (every scenario): the counts of clay, charcoal and blooms against the ledger of what was made and used (item_ledger.gd) and of iron ore against the bug-bash's own and the
# smelters' use, an item count that changed without a job explaining it (items); a charcoal burn or bloomery stuck in a state - a run whose timer stands still, lit with no time left, relining
# with no timer, an item waiting that the interaction would not offer to take, loaded and never lit for 10 game minutes (jobs / items); and, while star_mining is locked, ANY hidden name in
# any label, button, tooltip, rich text, hover line, HUD message or held-item name, or a hidden thing in the world (ui / items).
# THE THREE FIXES (checked in every scenario): a CLAY DEPOSIT with the wrong orientation (its clay edge must face the land beside it, its picture turned only in exact quarter turns, a straight
# bank on a stream cell: ui); a COLONIST THE PLAYER CANNOT SELECT within 3 attempts (every ~40 s a real click, as the interaction takes it, on a random colonist's body at that moment: the list must
# open on him, whatever his distance and whatever he is doing: ui); a DIG REFUSED BECAUSE OF LIGHT (scenario 9: a press with the pickaxe at a rock cell next to him must start the dig, lit,
# remembered or never seen: about two digs in five are made with no torch at all: jobs). A colonist who stays frozen by the cursor hover more than 3 s after the cursor is gone is a problem too.
# SCENARIO 11 (the Miners), run for 1, 2, 3 and 4 colonists with the Miner role (S11-1 .. S11-4): the scripted player goes down the mine now and then (the real door transition), marks random cells to dig
# with the Dig designation (boxes over rock, clicks that unmark, bedrock, cells never seen) and comes up again; the Miners dig, carry the ore and stone out, set torches (three in the box: they run
# out), wear their pickaxes (the fast wear; the scripted player mends them), get hungry and tired, sleep through nights and the player's own sleeps (the time skip), meet the ships, are put on
# Follow / Assist, and the game is saved and loaded under them (the mine, the crates, the toolboxes). Checked every second: a colonist in rock (his feet on a cell that is not floor), a colonist
# STUCK in the mine for more than 60 s (no movement, no strike, no cell dug), ore lost or duplicated (the older ore count), a CLAIM left on a cell nobody is digging, a mark nobody digs for 100 s
# while a free Miner could, a MARK that waits for the way to open and the Orders panel does not say so, a tool left in the mine, a torch lost or made (box + pockets + set = what there was),
# a colonist hidden without a reason (the view guard's own check, for everybody).
# SCENARIO 12 (the first day's fear): the friend and five settlers step ashore Frightened (the run lasts three game days, so they calm down and go to work inside it). The scripted player gives them
# orders of every kind (all must be refused, nothing changed), marks trees for "Anyone" and for a calm one, walks about, goes into houses, storage and the mine, sleeps through the
# night (the time skip), forces their hunger and tiredness, reads letters and now and then calms everybody. Checked every second: a Frightened one with a job, a tool, a load, a claim,
# a task or another stance, one left far behind while the player stands still, one standing on a door, a fear that outlives its time; two bubbles for one colonist, bubbles lying over
# one another or out of the window, a bubble shown while a letter is open.
# NAMES AND TYPES: every second the displayed name of what the player holds (the slot's text and the hover line), of every thing lying about (items, large stones) and the Orders
# text of whoever drags a heavy thing is compared with the thing's id (HeavyItem / Items: a large stone is never called a log, a log never a stone); every blueprint's delivered
# materials are checked against what it lists (a blueprint that holds a kind it does not list, or lists a kind nothing can deliver, can never be completed).
# BOULDERS, LARGE STONES, THE GANGPLANK: with a Builder or a Hauler in the run the bug-bash quarries a boulder now and then (the scripted player, hammer in hand), leaves a Forge blueprint
# with large stones and branches beside it, and the Builder drags the stones to it. Checked every second: a large stone lost or duplicated (stones in the world + stones used in
# blueprints and Forges = the bug-bash's + the quarry's), a finished tool that did not appear (where the Forge says it went: toolbox, hands or beside it), a hover text that does not
# match the place (inside a building no outdoor water or things; outdoors the ocean is "Sea water"), a person standing on the gangplank while it is pulled in, and the ship's picture
# over the boardwalk.
# It uses GameClock's self-check helpers (_c7_*, _c8_*, _c9_*, _c14_*, _c17_*, _c18_*) to build the worlds, so it needs game_clock.gd.

const CATEGORIES: Array = ["invisible", "stuck", "items", "claims", "jobs", "animation", "needs", "ui", "errors", "save"]
const ROLES: Array = [&"lumberjack", &"sawyer", &"builder", &"hauler", &"farmer", &"cook", &"smith"]
const TOOL_KINDS: Array = [&"axe", &"hammer", &"shovel", &"hoe", &"sickle", &"fire_starter", &"bucket", &"seed_bag", &"dough_board", &"pickaxe"]
const MAP: Rect2 = Rect2(-176, -176, 992, 992)   # (the island and its ring of ocean: 30 x 30 cells from (-5, -5); people are checked against the ocean itself)
const WaterMap = preload("res://scripts/water_map.gd")

var minutes: float = 10.0
var speed: float = 5.0
var scenarios: Array = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
var states: Array = ["fresh", "big"]
var roles_s1: Array = ROLES
var log_path: String = "res://tools/bugbash_log.txt"
var quit_at_end: bool = true
var wear_factor: int = 5
var rng := RandomNumberGenerator.new()

var world: Node = null
var clock: Node = null
var friend = null
var player = null
var colony: Node = null
var box = null
var scenario_name: String = ""
var state_name: String = ""
var kit: Dictionary = {}

var counts: Dictionary = {}
var firsts: Dictionary = {}
var by_scenario: Dictionary = {}
var _seen: Dictionary = {}
var _file: FileAccess = null
var _errors_pending: Array = []
var _messages_pending: Array = []
var _mutex := Mutex.new()
var _bug_logger = null
var _t_run: float = 0.0
var _runs: int = 0

# --- per-run bookkeeping for the checks
var _move: Dictionary = {}
var _item_base: Dictionary = {}
var _loose_prev: int = 0
var _claim_since: Dictionary = {}
var _job_starts: Dictionary = {}
var _last_job_id: int = 0
var _idle_for: float = 0.0
var _hidden_since: float = -1.0
var _hidden_state: int = -1
var _said_prev: Dictionary = {}
var _said_at: Dictionary = {}
var _guard_prev: int = 0
var _warn_prev: int = 0
var _sec_left: float = 1.0
var _frame_pos: Vector2 = Vector2.ZERO
var _entering_since: float = -1.0
var _hunger_zero_since: float = -1.0
var _rest_zero_since: float = -1.0
# Is a friend at energy 0 getting anywhere: where he was at the start of the 6 s now being looked at, and the answer for the last 6 s.
var _wind_from: Vector2 = Vector2.INF
var _wind_from_at: float = 0.0
var _wind_moving: bool = true
var _stats: Dictionary = {}

class BugLogger extends Logger:
	var owner_node = null
	# (the game's own prints that name a thing dropped by a timer: ColonistTools.drop_here's "ITEM DROPPED ... for N seconds" and the sleep time-out's "set down beside his house")
	func _log_message(message: String, error: bool) -> void:
		# (not this log's own PROBLEM lines, which quote them: each was caught again and made a new problem out of itself)
		if owner_node != null and not error and not message.begins_with("PROBLEM") and (message.begins_with("ITEM DROPPED") or message.contains("set down beside his house")):
			owner_node.collect_message(message.strip_edges())
	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, backtraces: Array) -> void:
		# (a missing optional art file says so once, on purpose: not a problem)
		if code.begins_with("Voyage art:") or rationale.begins_with("Voyage art:"):
			return
		if owner_node != null:
			var where: String = ""
			for bt in backtraces:
				where += " | " + str(bt).replace("
", " < ")
			owner_node.collect_error(error_type, "%s:%d %s %s%s" % [file.get_file(), line, code, rationale, where])

func collect_message(text: String) -> void:
	_mutex.lock()
	_messages_pending.append(text)
	_mutex.unlock()

func collect_error(error_type: int, text: String) -> void:
	_mutex.lock()
	_errors_pending.append([error_type, text])
	_mutex.unlock()

# --- Logging ---------------------------------------------------------------------------------------------------------------------

func _gtime() -> String:
	if clock == null:
		return "-"
	var tod: float = fposmod(clock.total_seconds(), clock.day_length) / clock.day_length * 24.0
	return "day %d %02d:%02d" % [clock.day, int(tod), int((tod - floorf(tod)) * 60.0)]

func _ctx() -> String:
	if friend == null or not is_instance_valid(friend):
		return "(no friend)"
	var ai = friend.order_ai
	var task: String = friend.orders.tasks_text() if friend.orders != null else ""
	return "%s | %s/%s | %s | role=%s task=[%s] stance=%s pos=(%d,%d) state=%s job='%s' held='%s' carry='%s'" % [_gtime(), scenario_name, state_name, "run %d" % _runs, ",".join(friend.orders.roles.map(func(r) -> String: return String(r))), task, friend.orders.name_now(), int(friend.position.x), int(friend.position.y), friend.State.keys()[friend.state], ai.work_job.describe() if ai.work_job != null else "-", ai.tools.held, ai.carrying.get("kind", &"")]

func _write(line: String) -> void:
	print(line)
	if _file != null:
		_file.store_line(line)
		_file.flush()

func _note(text: String) -> void:
	_write("[bugbash] " + text)

# Counts every occurrence; prints and logs the first of each (category, key) once.
func flag(cat: String, key: String, text: String) -> void:
	counts[cat] = int(counts.get(cat, 0)) + 1
	var bs: Dictionary = by_scenario.get(scenario_name + "/" + state_name, {})
	bs[cat] = int(bs.get(cat, 0)) + 1
	by_scenario[scenario_name + "/" + state_name] = bs
	var id: String = cat + "|" + key
	if _seen.has(id):
		return
	_seen[id] = true
	firsts[cat] = int(firsts.get(cat, 0)) + 1
	_write("PROBLEM [%s] %s\n    %s" % [cat, text, _ctx()])

# --- Start -----------------------------------------------------------------------------------------------------------------------

# What BB_NO_FEAR is for every scenario but the twelfth.
var _fear_env: String = "1"

func _ready() -> void:
	OS.set_environment("BB_FIXED_START", "1")
	if OS.get_environment("BB_NO_FEAR") != "":
		_fear_env = OS.get_environment("BB_NO_FEAR")
	OS.set_environment("BB_NO_FEAR", _fear_env)
	Engine.max_fps = 60
	minutes = float(OS.get_environment("BB_MINUTES")) if OS.get_environment("BB_MINUTES") != "" else 10.0
	speed = float(OS.get_environment("BB_SPEED")) if OS.get_environment("BB_SPEED") != "" else 5.0
	rng.seed = int(OS.get_environment("BB_SEED")) if OS.get_environment("BB_SEED") != "" else 1
	if OS.get_environment("BB_SCENARIOS") != "":
		scenarios = []
		for s in OS.get_environment("BB_SCENARIOS").split(","):
			scenarios.append(int(s))
	if OS.get_environment("BB_STATES") != "":
		states = Array(OS.get_environment("BB_STATES").split(","))
	if OS.get_environment("BB_ROLES") != "":
		roles_s1 = []
		for r in OS.get_environment("BB_ROLES").split(","):
			roles_s1.append(StringName(r))
	if OS.get_environment("BB_LOG") != "":
		log_path = OS.get_environment("BB_LOG")
	quit_at_end = OS.get_environment("BB_QUIT") != "0"
	wear_factor = int(OS.get_environment("BB_WEAR")) if OS.get_environment("BB_WEAR") != "" else 5
	_file = FileAccess.open(log_path, FileAccess.WRITE)
	_bug_logger = BugLogger.new()
	_bug_logger.owner_node = self
	OS.add_logger(_bug_logger)
	_note("bug-bash start: scenarios %s, states %s, %.0f game minutes each, speed x%.1f, seed %d, log %s" % [str(scenarios), str(states), minutes, speed, rng.seed, log_path])
	await get_tree().create_timer(0.2).timeout
	await _run_all()
	_finish()

func _exit_tree() -> void:
	if _bug_logger != null:
		OS.remove_logger(_bug_logger)
	Engine.time_scale = 1.0

func _run_all() -> void:
	for st in states:
		for sc in scenarios:
			scenario_name = "S%d" % sc
			state_name = st
			match sc:
				1:
					for role in roles_s1:
						scenario_name = "S1-" + String(role)
						await _run_one(st, [role], "roles")
				2:
					await _run_one(st, [], "switching")
				3:
					await _run_one(st, [&"lumberjack", &"builder"], "stances")
				4:
					await _run_one(st, [&"lumberjack", &"farmer"], "needs")
				5:
					await _run_one(st, [&"lumberjack", &"builder", &"farmer", &"cook"], "interruptions")
				6:
					await _run_one(st, [&"builder", &"hauler"], "doors")
				7:
					await _run_one(st, [&"sawyer"], "twoperson")
				8:
					await _run_one(st, [&"lumberjack"], "ship")
				9:
					await _run_one(st, [&"lumberjack", &"hauler"], "mine")
				10:
					scenario_name = "S10-locked"
					await _run_one(st, [&"hauler"], "chain", false)
					scenario_name = "S10-unlocked"
					await _run_one(st, [&"hauler"], "chain", true)
				11:
					var crews: Array = [1, 2, 3, 4]
					if OS.get_environment("BB_MINERS") != "":
						crews = [int(OS.get_environment("BB_MINERS"))]
					for n in crews:
						scenario_name = "S11-%d" % n
						_mn_n = n
						await _run_one(st, [], "miners")
				12:
					OS.set_environment("BB_NO_FEAR", "0")
					await _run_one(st, [&"lumberjack", &"builder", &"hauler"], "fear")
					OS.set_environment("BB_NO_FEAR", _fear_env)
				13:
					await _run_saveload(st)


# --- The worlds --------------------------------------------------------------------------------------------------------------------

func _new_world(st: String) -> void:
	if world != null and is_instance_valid(world):
		world.queue_free()
		world = null
		await get_tree().process_frame
		await get_tree().process_frame
	_runs += 1
	# (a letter left open by the last world's ship has stopped the game: the new world starts running)
	get_tree().paused = false
	if OS.get_environment("BB_LANDED") == "1" and st != "big":
		world = await LandingSites.landed_world(self, load("res://scenes/lumberjack_test.tscn"), int(OS.get_environment("BB_SEED")) if OS.get_environment("BB_SEED") != "" else 11)
		await get_tree().create_timer(0.3).timeout
		var landed_colony: Node = get_tree().get_first_node_in_group("colony")
		if OS.get_environment("BB_MINE") == "1":
			world.spawn_finished_mine()
		if OS.get_environment("BB_PIER") == "1":
			var site: Dictionary = Pier.first_site(get_tree(), 5, WaterMap.landing_point())
			if not site.is_empty():
				Pier.spawn(world, site["shore"], site["dir"], 5, true)
		await get_tree().create_timer(0.3).timeout
	else:
		world = load("res://scenes/lumberjack_test.tscn").instantiate()
		if st == "big":
			world.opening_mode = false
		add_child(world)
		await get_tree().create_timer(0.3).timeout
	clock = get_tree().get_first_node_in_group("game_clock")
	friend = get_tree().get_first_node_in_group("colonists")
	player = get_tree().get_first_node_in_group("player")
	colony = get_tree().get_first_node_in_group("colony")
	colony.friend_needs_tools = true
	# FAST WEAR: every action tick wears a tool by wear_factor units
	load("res://scripts/tool_config.gd").cfg().wear_per_tick = wear_factor
	if not colony.colonist_removed.is_connected(_on_colonist_removed):
		colony.colonist_removed.connect(_on_colonist_removed)
	_ship_state_since = {}
	_bb_set_time(clock.day, 0.2)
	player.state = player.State.FREE
	player.hands.clear()
	player.rest.value = 100.0
	player.hunger.value = 100.0
	friend.hunger.value = 100.0
	friend.rest.value = 100.0
	clock._c7_quiet_npcs(world, true)
	var picker_node: Node = get_tree().get_first_node_in_group("colonist_picker")
	if picker_node != null:
		picker_node.override_world = Vector2(-9999.0, -9999.0)
	# the guards of the game fix what they find: here they only look (the bug-bash reports, it does not hide)
	var vg = get_tree().get_first_node_in_group("colonist_view_guard")
	if vg != null:
		vg.set_process(false)
	kit = {}
	box = get_tree().get_first_node_in_group("toolboxes")
	if st == "big":
		await _build_big()
	if box == null:
		box = clock._c8_box(world, friend.position + Vector2(-40, 30), _standard_tools())
		await get_tree().process_frame
	friend.order_ai.release_all(true)
	friend.orders.clear_work()
	friend.set_stance(0)

func _standard_tools() -> Array:
	return [[&"axe", 0], [&"hammer", 0], [&"shovel", 0], [&"hoe", 0], [&"sickle", 0], [&"fire_starter", 0], [&"bucket", 0], [&"seed_bag", 6], [&"pickaxe", 0]]

# Where outdoor work is put "near the friend": where he stands, or, while he is underground or in a room, beside the toolbox (else the landing). Searched round a point in there, no
# ground is ever found: each search ran out to its full 600 px, over half a second in one frame (the "slow frame near the mine" with the player down there), and the supplies piled up.
func _supply_here() -> Vector2:
	if not _in_interior(friend.position):
		return friend.position
	if box != null and is_instance_valid(box) and not _in_interior(box.global_position):
		return box.global_position
	return WaterMap.landing_point()

func _free(near: Vector2, size: Vector2 = Vector2(70, 50)) -> Vector2:
	if _in_interior(near):
		near = _supply_here()
	var spot: Vector2 = clock._c7_free_spot(near, size)
	if spot == Vector2.INF:
		# (a crowded map: the search finds no place within reach; something placed at INF would send the colonist there, so a wider search, else the nearest point on the map)
		spot = load("res://scripts/ground_placement.gd").find_free_ground_near(get_tree(), near, size, Rect2(0, 0, 640, 640), 600.0)
	if spot == Vector2.INF:
		spot = Vector2(clampf(near.x, 20.0, 620.0), clampf(near.y, 20.0, 620.0))
	return spot

func _build_big() -> void:
	var door: Vector2 = friend.home.door_position() if friend.home != null else friend.position
	box = clock._c8_box(world, _free(door + Vector2(60, 70), Vector2(50, 40)), _standard_tools())
	var m: Node2D = load("res://scripts/plot_manager.gd").get_for(get_tree())
	var origin: Vector2i = clock._c17_field(5, 3)
	kit["field"] = []
	if origin != Vector2i(-1, -1):
		for c in clock._c17_cells(origin, 5, 3):
			m.set_farm(c)
			kit["field"].append(c)
	kit["kitchen"] = await clock._c18_kitchen(world, 12, true, 4, 2, true)
	kit["storage"] = clock._c7_storage(world, _free(door + Vector2(120, 100), Vector2(70, 60)))
	kit["storage"].add_planks(6)
	_bb_forge(door + Vector2(170, 20))
	kit["pit"] = clock._c14_pit(world, _free(door + Vector2(-120, 110), Vector2(70, 60)))
	kit["house"] = clock._c9_house(world, _free(door + Vector2(-150, 40), Vector2(80, 70)))
	var room: Node2D = kit["house"].get_interior()
	var bed = load("res://scenes/Building.tscn").instantiate()
	bed.building_type = load("res://assets/wooden_bed_type.tres")
	bed.position = room.to_world(Vector2(44, 100))
	world.add_child(bed)
	bed.planks_ready = bed.plank_cost
	bed.finish_building()
	await get_tree().process_frame
	kit["bed"] = bed
	friend.position = _free(door + Vector2(20, 60), Vector2(30, 30))

# --- One run ----------------------------------------------------------------------------------------------------------------------

func _run_one(st: String, roles: Array, kind: String, star: bool = false) -> void:
	state_name = st
	await _new_world(st)
	Engine.time_scale = speed
	for r in roles:
		friend.orders.toggle_role(r)
	_play_roles = roles if kind != "switching" else ROLES
	if kind == "ship" or kind == "chain" or kind == "miners" or kind == "fear":
		_setup_ship()
	_fear_kind = kind == "fear"
	if _fear_kind:
		_setup_fear()
	_setup_mine(kind)
	_setup_chain(kind, star)
	await _setup_miners(kind)
	_morning_at = -1.0
	_carry_end_at = -1.0
	_panel_end_at = -1.0
	_panel_hold = false
	_placed_bps = []
	_reset_checks()
	var start: float = clock.total_seconds()
	# (the ship run covers three days: a ship a day)
	var until: float = start + minutes * 60.0 * (3.0 if kind == "ship" else (3.0 if kind == "fear" else (2.0 if kind == "chain" else 1.0)))
	_note("run %d: %s on the %s start, roles %s" % [_runs, scenario_name, st, str(roles)])
	_t_run = 0.0
	var next_supply: float = 0.0
	var next_event: float = rng.randf_range(20.0, 40.0)
	var real0: int = Time.get_ticks_msec()
	while clock.total_seconds() < until:
		await get_tree().process_frame
		# (The sleep skip hands the speed back as the game had it, 1x, when the player wakes: the bug-bash takes its own speed again.)
		var ff: Node = get_node_or_null("/root/FastForward")
		if (ff == null or not ff.locked) and not is_equal_approx(Engine.time_scale, speed):
			Engine.time_scale = speed
		var delta: float = get_process_delta_time()
		_t_run += delta
		_check_frame(delta)
		_sec_left -= delta
		if _sec_left <= 0.0:
			_sec_left = 1.0
			_check_second()
		if _t_run >= next_supply:
			next_supply = _t_run + 25.0
			await _supply()
		if _t_run >= next_event:
			await _drive(kind)
			next_event = _t_run + _event_gap(kind)
		_script_player(kind, delta)
		_read_letter_tick(delta)
		if friend.dead:
			flag("needs", "friend dead", "the friend died (hunger %.0f rest %.0f)" % [friend.hunger.value, friend.rest.value])
			break
		if OS.get_environment("BB_TRACE") != "" and Time.get_ticks_msec() - _beat > 10000:
			_beat = Time.get_ticks_msec()
			_note("beat: clock %.1f speed x%.2f scale %.1f paused %s player %d friend %d hidden %s" % [clock.total_seconds(), clock.clock_speed_multiplier, Engine.time_scale, get_tree().paused, player.state, friend.state, str(friend.hidden_by.keys())])
		if Time.get_ticks_msec() - real0 > 40 * 60 * 1000:
			_note("run stopped: 40 real minutes")
			break
	Engine.time_scale = 1.0
	_collect_errors()
	if kind == "ship":
		var sh = colony.ship
		_note("ship run: %d ship(s) arrived, %d settler(s) landed, %d sailed home, %d colonist(s) now, %d letter(s), last reply sent %s, %d agreed for the next ship; the player slept %d time(s), %d ship(s) docked while he slept" % [sh.ships_arrived, sh.settlers_total, sh.passengers_total, colony.colonists.size(), sh.letters.size(), sh.last_reply_sent, sh.agreed, _sleeps_started, _slept_arrivals])
	if kind == "mine" and _mine != null and is_instance_valid(_mine):
		_note("mine run (the dark): %d dig(s) made with no torch at all, %d refused for light; %d selection click test(s), %d failed" % [_mine_dark_digs, _mine_dark_refused, _sel_tests, _sel_fail])
		_note("mine run: %d visit(s) underground, %d cell(s) dug, %d torch(es) built, %d torch(es) taken off and %d moved, %d night(s) slept, %d ore left in the rock of %d, %d ore items in the world, the player %s" % [_mine_visits, _mine.dug_total, _mine_torches, _mine_torch_takes, _mine_torches_moved, _mine_sleeps, _mine.ore_total(), _mine_ore_base, _count_ore(), "underground" if player.inside_building is MineEntrance else "outside"])
	if kind == "fear":
		_note("fear run: %s; %d colonist(s) now, %d still frightened" % [str(_fear_stat), colony.colonists.size(), colony.colonists.filter(func(c) -> bool: return is_instance_valid(c) and c.fear.active).size()])
	if kind == "chain":
		_note("chain run (%s): %s; %d clay dug in all, %d clay in the world, %d charcoal, %d blooms, %d iron ingots; the player slept %d time(s)" % ["star_mining unlocked" if Unlocks.is_unlocked("star_mining") else "star_mining locked", str(_ch_stat), ClayDeposit.clay_dug_total, ItemLedger.in_world(get_tree(), &"clay"), ItemLedger.in_world(get_tree(), &"charcoal"), ItemLedger.in_world(get_tree(), &"bloom"), _count_ingots(), _ch_stat.get("sleeps", 0)])
	_note("run %d done: %.0f game seconds in %.0f real seconds" % [_runs, clock.total_seconds() - start, (Time.get_ticks_msec() - real0) / 1000.0])
	_stats[scenario_name + "/" + st] = {"game_s": clock.total_seconds() - start}
	_note("tool wear (x%d): %d repair(s) by the Smith or by hand, %d tool(s) made, %d mended by the scripted player, %d iron ingot(s) used, %d added by the bug-bash, %d from ships" % [wear_factor, _repairs, _made_events, _mend_events, load("res://scripts/forge.gd").ingots_used_total - _forge_used0, _ingots_added, (int(colony.ship.supplies_total) if colony.ship != null else 0) - _ship_supplied0])

func _event_gap(kind: String) -> float:
	match kind:
		"switching":
			return rng.randf_range(20.0, 40.0)
		"stances":
			return rng.randf_range(8.0, 20.0)
		"needs":
			return rng.randf_range(25.0, 50.0)
		"interruptions":
			return rng.randf_range(6.0, 15.0)
		"doors", "twoperson":
			return rng.randf_range(15.0, 30.0)
		"ship":
			return rng.randf_range(7.0, 15.0)
		"miners":
			return rng.randf_range(10.0, 24.0)
		"fear":
			return rng.randf_range(4.0, 9.0)
	return 9999.0

func _finish() -> void:
	Engine.time_scale = 1.0
	load("res://scripts/tool_config.gd").cfg().wear_per_tick = 1
	_collect_errors()
	_write("")
	_write("[bugbash] === RESULT (%d runs) ===" % _runs)
	var total: int = 0
	var distinct: int = 0
	var failed: int = 0
	for cat in CATEGORIES:
		var n: int = int(counts.get(cat, 0))
		var d: int = int(firsts.get(cat, 0))
		total += n
		distinct += d
		if d > 0:
			failed += 1
		_write("SELF-CHECK: %-10s %s (%d distinct problems, %d occurrences)" % [cat, "OK" if d == 0 else "FAIL", d, n])
	_write("SELF-CHECK: total %d categories failing of %d; %d distinct problems; %d occurrences" % [failed, CATEGORIES.size(), distinct, total])
	_write("[bugbash] per scenario (category: occurrences): " + str(by_scenario))
	_write("[bugbash] spatial index compared with a full scan %d time(s)" % index_checks)
	if probe_asked > 0:
		_write("[bugbash] lookups asked both ways during play: %d" % probe_asked)
	if _file != null:
		_file.close()
		_file = null
	if quit_at_end:
		get_tree().quit()

func _collect_errors() -> void:
	_mutex.lock()
	var list: Array = _errors_pending.duplicate()
	_errors_pending.clear()
	var messages: Array = _messages_pending.duplicate()
	_messages_pending.clear()
	_mutex.unlock()
	# a tool (or what he carried) put on the ground by a timeout is never right: it stays in his hands
	for m in messages:
		var text_m: String = String(m)
		if text_m.begins_with("ITEM DROPPED") and not text_m.contains(" seconds"):
			continue
		flag("items", "timeout drop:" + text_m.substr(0, 80), "dropped by a timeout: " + text_m.substr(0, 300))
	for e in list:
		var kind: String = ["error", "warning", "script error", "shader error"][clampi(int(e[0]), 0, 3)]
		var text: String = String(e[1])
		# the warnings that are the game's own polite notes about missing art are listed apart, not counted as problems
		if int(e[0]) == 1 and (text.contains("CharacterAnimator: no animation") or text.contains("the player has none yet")):
			_note("missing art (once): " + text)
			continue
		flag("errors", kind + ": " + text.substr(0, 120), "%s: %s" % [kind, text.substr(0, 900)])

# --- The checks --------------------------------------------------------------------------------------------------------------------

func _reset_checks() -> void:
	_check_edge_rule()
	_move = {"pos": friend.position, "since": 0.0, "key": ""}
	_item_base = _count_items()
	_loose_prev = _loose_ids().size()
	_loose_ids_prev = _loose_ids()
	_claim_since = {}
	_job_starts = {}
	_last_job_id = 0
	_idle_for = 0.0
	_hidden_since = -1.0
	_said_prev = {}
	_said_at = {}
	_guard_prev = 0
	_entering_since = -1.0
	_hunger_zero_since = -1.0
	_rest_zero_since = -1.0
	_wind_from = Vector2.INF
	_overlay_bad = 0
	_anim_bad = 0
	_status_bad = 0
	_pit_bad = 0
	_stale_status_since = -1.0
	_swept_prev = 0
	_stuck_events_prev = friend.order_ai.stuck_events
	_stuck_events_t = 0.0
	var gd = get_tree().get_first_node_in_group("held_item_guard")
	_guard_prev = gd.violations if gd != null else 0
	_warn_prev = CharacterAnimator.warnings_given
	_t_sec = 0.0
	_reset_tool_checks()

var _loose_ids_prev: Dictionary = {}
var _overlay_bad: int = 0
var _anim_bad: int = 0
var _status_bad: int = 0
var _pit_bad: int = 0
var _stale_status_since: float = -1.0
var _swept_prev: int = 0
var _stuck_events_prev: int = 0
var _stuck_events_t: float = 0.0
var _t_sec: float = 0.0
var _supplied_ids: Dictionary = {}

# Every tool-like thing in the world, held or stored, by kind.
func _count_items() -> Dictionary:
	var out: Dictionary = {}
	for k in TOOL_KINDS:
		out[k] = 0
	for g in ["hammers", "shovels", "axes"]:
		var kind: StringName = {"hammers": &"hammer", "shovels": &"shovel", "axes": &"axe"}[g]
		for n in get_tree().get_nodes_in_group(g):
			if not n.is_queued_for_deletion():
				out[kind] += 1
	for it in get_tree().get_nodes_in_group("ground_items"):
		if out.has(it.kind) and not it.is_queued_for_deletion():
			out[it.kind] += 1
	for b in get_tree().get_nodes_in_group("dough_boards"):
		if not b.is_queued_for_deletion():
			out[&"dough_board"] += 1
	for tb in get_tree().get_nodes_in_group("toolboxes"):
		for e in tb.contents:
			if out.has(e["kind"]):
				out[e["kind"]] += int(e.get("count", 1))
	for crate in get_tree().get_nodes_in_group("crates"):
		out[&"seed_bag"] += crate.bags.size()
		# (the starting crate also keeps buckets and dough boards)
		for kind_in_crate in [&"bucket", &"dough_board"]:
			if out.has(kind_in_crate):
				out[kind_in_crate] += crate.count_of(kind_in_crate)
	for c in colony.colonists:
		if is_instance_valid(c) and out.has(c.order_ai.tools.held):
			out[c.order_ai.tools.held] += 1
	if player != null and out.has(player.held_tool):
		out[player.held_tool] += 1
	return out

func _rebase_items() -> void:
	_item_base = _count_items()
	_loose_ids_prev = _loose_ids()

# The loose tools lying in the world (their instance ids).
func _loose_ids() -> Dictionary:
	var out: Dictionary = {}
	for g in ["hammers", "shovels", "axes"]:
		for n in get_tree().get_nodes_in_group(g):
			if not n.is_queued_for_deletion():
				out[n.get_instance_id()] = {"kind": g, "pos": n.global_position}
	for it in get_tree().get_nodes_in_group("ground_items"):
		if TOOL_KINDS.has(it.kind) and not it.is_queued_for_deletion() and not (it.get_parent() != null and it.get_parent().is_in_group("tables")):
			out[it.get_instance_id()] = {"kind": it.kind, "pos": it.global_position}
	return out

func _in_interior(p: Vector2) -> bool:
	return p.x >= 2000.0

# The scripted player put beside the friend, only where he could really be: with the friend down the mine or indoors that spot is in a room's coordinates, and a player put there
# without going in counts as outdoors, far past the shore (the camera cannot follow him, and the free settlers walk off after him into the ocean). Else he stays where he is.
func _beside_friend(offset: Vector2) -> void:
	var at: Vector2 = friend.position + offset
	var inside: bool = player.inside_building != null
	if player.transitioning or _in_interior(at) != inside or (not inside and WaterMap.is_ocean(WaterMap.tile_of(at))):
		return
	player.position = at

func _asleep_or_hidden_ok() -> bool:
	return friend.state in [friend.State.INSIDE, friend.State.ON_BED, friend.State.ENTERING, friend.State.SLEEPING_OUTSIDE]

var _frame_ms_prev: int = 0
var _start_window_mode: int = -1
var _slow_said: Dictionary = {}

# THE FRAME TIME AND THE WINDOW: every frame the REAL time since the last one is looked at (the game's own speed-up does not matter): a frame over 250 ms while the player is underground or
# within 5 s of going down or up (the mine guard's watch) is a problem (ui); the window mode is compared with the one the run started in (nothing in the game changes it) and a colonist
# (colonists do go down the mine now: the Miners, the Hauler for what lies there, and Follow / Assist: their own checks are _check_miners.)
func _check_window_and_frames() -> void:
	var now_ms: int = Time.get_ticks_msec()
	if _start_window_mode < 0:
		_start_window_mode = DisplayServer.window_get_mode()
	var real: int = now_ms - _frame_ms_prev if _frame_ms_prev > 0 else 0
	_frame_ms_prev = now_ms
	var mode: int = DisplayServer.window_get_mode()
	if mode != _start_window_mode:
		flag("ui", "window mode changed", "the window mode went from %d to %d" % [_start_window_mode, mode])
		_start_window_mode = mode
	var guard: Node = get_tree().get_first_node_in_group("mine_guard")
	var near: bool = player != null and (player.get("inside_building") is MineEntrance or (guard != null and guard._now < guard.watch_until))
	if near and real > 250 and not (player.state == player.State.SLEEPING):
		flag("ui", "slow frame near the mine", "a frame took %d ms (real time) near the mine (player state %s, underground %s)" % [real, str(player.state), str(player.get("inside_building") is MineEntrance)])

func _check_frame(delta: float) -> void:
	_check_window_and_frames()
	_check_idle_notice(delta)
	if _fear_kind:
		_check_bubbles()
	_check_progress_resets()
	if friend == null or not is_instance_valid(friend) or friend.dead:
		return
	# --- invisible or missing
	var vg = get_tree().get_first_node_in_group("colonist_view_guard")
	if vg != null:
		var why: String = vg.problem(friend)
		if why != "":
			flag("invisible", "view:" + why.split(" ")[0] + ":" + str(friend.State.keys()[friend.state]), why)
	if not friend.position.is_finite():
		flag("invisible", "position not finite", "his position is %s" % str(friend.position))
	elif not MAP.has_point(friend.position) and not _in_interior(friend.position):
		flag("invisible", "outside map", "he is outside the map at (%d, %d)" % [friend.position.x, friend.position.y])
	elif not _in_interior(friend.position) and WaterMap.is_ocean(WaterMap.tile_of(friend.position)):
		flag("invisible", "in the ocean", "he is in the ocean at (%d, %d), state %s" % [friend.position.x, friend.position.y, friend.State.keys()[friend.state]])
	if friend.state == friend.State.ENTERING:
		if _entering_since < 0.0:
			_entering_since = _t_run
		elif _t_run - _entering_since > 8.0:
			flag("invisible", "frozen entering", "stuck in the door transition (ENTERING) for %d s" % int(_t_run - _entering_since))
	else:
		_entering_since = -1.0
	# a hide that outlasts its reason is the guard's business; one that just goes on for ever while he awake and "working" is a freeze
	if not friend.visible and not _asleep_or_hidden_ok():
		if _hidden_since < 0.0 or _hidden_state != friend.state:
			_hidden_since = _t_run
			_hidden_state = friend.state
		elif _t_run - _hidden_since > 90.0 * 1.0:
			flag("invisible", "long hide", "hidden for %d s in state %s (hidden_by %s)" % [int(_t_run - _hidden_since), friend.State.keys()[friend.state], str(friend.hidden_by.keys())])
	else:
		_hidden_since = -1.0

# The spatial index against a full scan of the groups and of the water (every 5 s): a thing that moved or changed without telling it.
var _index_wait: int = 0
var index_checks: int = 0

func _check_index() -> void:
	_index_wait -= 1
	if _index_wait > 0:
		return
	_index_wait = 5
	index_checks += 1
	var grid: Array = NavGrid.world().check(get_tree())
	if not grid.is_empty():
		flag("errors", "navigation grid", "the navigation grid differs from a recomputation (%d): %s" % [grid.size(), str(grid.slice(0, 3))])
	var wrong: Array = SpatialIndex.world().check(get_tree()) + SpatialIndex.check_water()
	if not wrong.is_empty():
		flag("errors", "spatial index", "the spatial index differs from a full scan (%d): %s" % [wrong.size(), str(wrong.slice(0, 3))])

func _check_second() -> void:
	if friend == null or not is_instance_valid(friend) or friend.dead:
		return
	_collect_errors()
	_check_colony()
	_check_ship()
	_check_camera()
	_check_ship_reach()
	_check_farm_seed()
	_check_water()
	_check_tools()
	_check_ground()
	_check_mine()
	_check_miners()
	_check_lost_in_mine()
	_check_index()
	if OS.get_environment("BB_PROBE") == "1":
		_probe()
	_check_light()
	_check_chain()
	_check_clay()
	if _fear_kind:
		_check_fear()
	var ai = friend.order_ai
	var t_now: float = Time.get_ticks_msec() / 1000.0
	# --- stuck
	_check_stuck(ai)
	# repeated messages
	for key in ai.said_count.keys():
		var n: int = int(ai.said_count[key])
		if n > int(_said_prev.get(key, 0)):
			var last: float = float(_said_at.get(key, -1000.0))
			if _t_run - last < 30.0 * 1.0 and last > 0.0:
				flag("stuck", "repeat:" + str(key), "the message '%s' was said again after %d s" % [str(key), int(_t_run - last)])
			_said_at[key] = _t_run
			_said_prev[key] = n
	# --- items
	var now: Dictionary = _count_items()
	for k in TOOL_KINDS:
		if int(now[k]) != int(_item_base.get(k, 0)):
			flag("items", "count:%s:%d>%d" % [k, int(_item_base.get(k, 0)), int(now[k])], "the number of %s went from %d to %d (held + lying + stored)" % [k, int(_item_base.get(k, 0)), int(now[k])])
			_item_base[k] = now[k]
	var gd = get_tree().get_first_node_in_group("held_item_guard")
	if gd != null and gd.violations > _guard_prev:
		flag("items", "guard:" + gd.last_message.substr(0, 60), "held-item guard: " + gd.last_message)
		_guard_prev = gd.violations
	var loose: Dictionary = _loose_ids()
	for id in loose.keys():
		var lp: Vector2 = loose[id]["pos"]
		if lp.x < 1500.0 and WaterMap.is_water(WaterMap.tile_of(lp)) and WaterMap.kind_at_tile(WaterMap.tile_of(lp)) != WaterMap.SHALLOW:
			flag("items", "item in the water", "a %s lies in the water at (%d, %d)" % [loose[id]["kind"], lp.x, lp.y])
		if not _loose_ids_prev.has(id) and not _supplied_ids.has(id):
			var d: float = (loose[id]["pos"] as Vector2).distance_to(friend.position)
			# (a tool set down to take up a heavy load is meant to lie there)
			var lying: Object = instance_from_id(id)
			if d < 120.0 and friend.order_ai.tools.held == &"" and not (lying != null and lying.has_meta(&"set_down_by")):
				flag("items", "dropped:" + str(loose[id]["kind"]), "a %s now lies on the ground at (%d, %d), %d px from him, and he holds nothing: dropped or left behind" % [loose[id]["kind"], loose[id]["pos"].x, loose[id]["pos"].y, d])
	_loose_ids_prev = loose
	if ai.hands.count() > 1 or (ai.tools.held != &"" and not ai.carrying.is_empty()):
		flag("items", "two items", "he holds more than one thing: tool '%s', carrying '%s', log %s" % [ai.tools.held, str(ai.carrying), str(ai.dragger.is_dragging())])
	# held item vs animation
	_check_animation(ai)
	# --- claims
	_check_claims(ai)
	# --- jobs
	_check_jobs(ai)
	# --- needs
	_check_needs()
	# --- ui
	_check_ui(ai)

func _check_stuck(ai) -> void:
	var s = friend.State
	var moving_state: bool = friend.state in [s.WALKING, s.MOVING_IN, s.RETURNING, s.TO_BED, s.TO_SLEEP_SPOT, s.TO_BUSH, s.TO_CRATE]
	var job_moving: bool = false
	if friend.state == s.ORDERED and ai.work_job != null and not ai.working and not friend.animator.in_work:
		var ph: String = str(ai.work_job.get("phase")) if "phase" in ai.work_job else ""
		job_moving = not (ph in ["wait", "inside", "crate", "free", "act", "work", "press", "thresh"])
	var key: String = "%s/%s" % [friend.State.keys()[friend.state], ai.work_job.describe() if ai.work_job != null else "-"]
	if (moving_state or job_moving) and friend.visible:
		if friend.position.distance_to(_move["pos"]) > 1.0 or _move["key"] != key:
			_move = {"pos": friend.position, "since": _t_run, "key": key}
		elif _t_run - float(_move["since"]) > 15.0:
			flag("stuck", "nomove:" + key, "no position change for %d s while the state says moving: %s" % [int(_t_run - float(_move["since"])), key])
			_move["since"] = _t_run
	else:
		_move = {"pos": friend.position, "since": _t_run, "key": key}
	# endless path retries
	if ai.stuck_events - _stuck_events_prev > 20 and _t_run - _stuck_events_t < 60.0:
		flag("stuck", "retries", "%d path retries (stuck events) within a minute" % (ai.stuck_events - _stuck_events_prev))
	if _t_run - _stuck_events_t >= 60.0:
		_stuck_events_t = _t_run
		_stuck_events_prev = ai.stuck_events

func _check_animation(ai) -> void:
	if friend.animator.in_work or _asleep_or_hidden_ok() or friend.state == friend.State.HELPING_CARRY or not friend.visible:
		_anim_bad = 0
		return
	var held: Dictionary = friend.carry_state()
	var frames: SpriteFrames = friend.sprite_frames
	var want_walk: StringName = CharacterAnimator.walk_name(frames, held)
	var want_idle: StringName = CharacterAnimator.idle_name(frames, held)
	var anim: StringName = friend.animation
	var standing_pics: Array = [&"walk", &"idle", want_walk, want_idle]
	if not (anim in standing_pics) and not String(anim).begins_with("carry_"):
		_anim_bad += 1
	elif anim != want_walk and anim != want_idle and String(anim).begins_with("carry_"):
		_anim_bad += 1
	else:
		_anim_bad = 0
	if _anim_bad >= 3:
		flag("animation", "mismatch:%s>%s" % [anim, want_walk], "the animation '%s' does not match what he holds (expects '%s' / '%s')" % [anim, want_walk, want_idle])
	# the little picture above his head must not be drawn on top of an animation that already shows the item
	if ai.carry_sprite != null and ai.carry_sprite.visible:
		if not CharacterAnimator.needs_overlay(anim, friend.carried_state()):
			_overlay_bad += 1
			if _overlay_bad >= 2:
				flag("animation", "overlay twice:" + str(anim), "the overlay is shown while the animation '%s' already shows the item (drawn twice)" % anim)
		else:
			_overlay_bad = 0
	else:
		_overlay_bad = 0
	# poses: the pit saw and the bed
	for pit in get_tree().get_nodes_in_group("pit_saws"):
		var pose_hidden: bool = friend.hidden_by.has(&"pose")
		if pose_hidden and pit.state != pit.State.SAWING:
			_pit_bad += 1
			if _pit_bad >= 3:
				flag("animation", "pose without saw", "he is hidden by the saw pose but the pit saw is not sawing (state %s)" % str(pit.State.keys()[pit.state]))
		else:
			_pit_bad = 0
	if friend.state == friend.State.ON_BED and friend.visible and friend.animation != &"asleep":
		flag("animation", "bed pose", "he lies on a bed but shows '%s' instead of the asleep picture" % friend.animation)

func _check_claims(ai) -> void:
	# a tool reservation (the toolbox shows "Reserved by Friend") with no job behind it for several seconds
	if ai.tools.reserving() and ai.work_job == null and ai.job.is_empty() and ai.assist_cook == null and friend.state == friend.State.ORDERED:
		_res_orphan += 1
		if _res_orphan >= 6:
			flag("claims", "tool reservation orphan", "a toolbox reservation (%s) is held with no job behind it for %d s" % [str(ai.tools._res.get("kind", "")), _res_orphan])
	else:
		_res_orphan = 0
	var m: Node2D = load("res://scripts/plot_manager.gd").get_for(get_tree())
	var job = ai.work_job
	# (a CarryJob - what he holds from an earlier job goes on to its place - wraps the real job, which holds the claims: a plank he carries to a blueprint goes on to hammer it)
	if job != null and "inner" in job and job.inner != null:
		job = job.inner
	var now_t: float = _t_run
	var current: Dictionary = {}
	# claims of freed holders
	for c in m.claims.keys():
		var holder = m.claims[c]
		if not is_instance_valid(holder):
			flag("claims", "freed holder", "a plot cell claim of a freed colonist stays at %s" % str(c))
		elif holder == friend:
			var ok: bool = (job != null and "cell" in job and job.cell == c) or (not ai.job.is_empty() and ai.job.get("cell") == c)
			current["cell%s" % str(c)] = true
			if not ok:
				_claim_orphans["cell%s" % str(c)] = int(_claim_orphans.get("cell%s" % str(c), 0)) + 1
				if _claim_orphans["cell%s" % str(c)] >= 4:
					flag("claims", "cell orphan", "he holds the claim on plot cell %s but is not working it" % str(c))
			else:
				_claim_orphans.erase("cell%s" % str(c))
	for t in get_tree().get_nodes_in_group("trees"):
		if t.claimed_by == friend or t.log_claimed_by == friend:
			var id: String = "tree%d" % t.get_instance_id()
			current[id] = true
			var ok2: bool = (job != null and "tree_node" in job and job.tree_node == t) or (not ai.job.is_empty() and ai.job.get("target") == t) or ai.drag_tree == t or ai.dragger.is_dragging()
			if not ok2:
				_claim_orphans[id] = int(_claim_orphans.get(id, 0)) + 1
				if _claim_orphans[id] >= 4:
					flag("claims", "tree orphan", "he holds the claim on a tree at (%d, %d) but his job is '%s'" % [t.position.x, t.position.y, job.describe() if job != null else "none"])
			else:
				_claim_orphans.erase(id)
		elif (t.claimed_by != null and not is_instance_valid(t.claimed_by)):
			flag("claims", "tree freed holder", "a tree is claimed by a freed object")
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.get("claimed_by") == friend:
			var id2: String = "bp%d" % b.get_instance_id()
			current[id2] = true
			var ok3: bool = job != null and "bp" in job and job.bp == b
			if not ok3:
				_claim_orphans[id2] = int(_claim_orphans.get(id2, 0)) + 1
				if _claim_orphans[id2] >= 4:
					flag("claims", "blueprint orphan", "he holds the claim on the blueprint '%s' (planks %d/%d, state %s, claimed_by %s) but his job is '%s' on '%s', phase '%s', job claimed_by %s, held '%s'" % [b.display_name() if b.has_method("display_name") else str(b.name), b.planks_ready, b.plank_cost, str(b.state), str(b.claimed_by), (job.describe() if job != null else "none"), (str(job.bp.name) if job != null and "bp" in job and job.bp != null and is_instance_valid(job.bp) else "-"), (str(job.phase) if job != null else "-"), (str(job.claimed_by) if job != null else "-"), ai.tools.held])
			else:
				_claim_orphans.erase(id2)
	for g in ["grinding_stones", "dough_boards", "campfires", "tables"]:
		for n in get_tree().get_nodes_in_group(g):
			if n.has_meta(&"cook_reserved_by") and n.get_meta(&"cook_reserved_by") == friend:
				var id3: String = "res%d" % n.get_instance_id()
				current[id3] = true
				var ok4: bool = (job != null and "stone" in job and (job.stone == n or job.board == n or job.fire == n or job.table == n)) or (ai.assist_cook != null and (ai.assist_cook.stone == n or ai.assist_cook.board == n or ai.assist_cook.fire == n or ai.assist_cook.table == n))
				if not ok4:
					_claim_orphans[id3] = int(_claim_orphans.get(id3, 0)) + 1
					if _claim_orphans[id3] >= 4:
						flag("claims", "station reserve orphan", "a %s is reserved for him but no cook job uses it" % g)
				else:
					_claim_orphans.erase(id3)
			elif n.has_meta(&"cook_reserved_by") and n.get_meta(&"cook_reserved_by") != null and not is_instance_valid(n.get_meta(&"cook_reserved_by")):
				flag("claims", "station freed holder", "a %s is reserved for a freed colonist" % g)
	# a claim held for over a minute with no progress at all
	for id4 in current.keys():
		if not _claim_since.has(id4):
			_claim_since[id4] = {"t": now_t, "strikes": ai.strikes, "pos": friend.position}
		else:
			var rec: Dictionary = _claim_since[id4]
			if ai.strikes != rec["strikes"] or friend.position.distance_to(rec["pos"]) > 4.0 or _asleep_or_hidden_ok():
				_claim_since[id4] = {"t": now_t, "strikes": ai.strikes, "pos": friend.position}
			elif now_t - float(rec["t"]) > 60.0 and not (friend.state in [friend.State.HELPING_CARRY, friend.State.AT_WORK]) and not ai.working:
				flag("claims", "no progress:" + id4.substr(0, 5), "a claim (%s) has been held for %d s with no progress" % [id4, int(now_t - float(rec["t"]))])
				_claim_since[id4] = {"t": now_t, "strikes": ai.strikes, "pos": friend.position}
	for id5 in _claim_since.keys():
		if not current.has(id5):
			_claim_since.erase(id5)

var _claim_orphans: Dictionary = {}
var _res_orphan: int = 0
var _trace_fail: String = ""
var _beat: int = 0
var _msg_until: float = -1.0
var _tool_msg_until: float = -1.0

# (A job that carries another one: where that one is going, for the trace.)
func _trace_inner(job) -> String:
	var inner = job.get("inner")
	if inner == null:
		inner = job
	var room = inner.get("_room")
	return " | %s room_spot %s hand_over %s door %s" % [inner.get("phase"), str(inner.get("_room_spot")), str(inner._hand_over_spot()) if inner.has_method("_hand_over_spot") else "-", str(room.door_world()) if room != null and is_instance_valid(room) else "-"]

func _check_jobs(ai) -> void:
	var job = ai.work_job
	if OS.get_environment("BB_TRACE") != "" and ai.fail_text != _trace_fail:
		_trace_fail = ai.fail_text
		_note("trace: message '%s' at %s" % [ai.fail_text, _gtime()])
	if job != null and job.get_instance_id() != _last_job_id:
		_last_job_id = job.get_instance_id()
		var d: String = job.describe() + "#" + str(job.get("target").get_instance_id() if job.get("target") != null and is_instance_valid(job.get("target")) else 0)
		if OS.get_environment("BB_TRACE") != "":
			_note("trace: job '%s' (%s) target %s at %s, pos (%.1f,%.1f)%s" % [d, job.get_script().get_global_name() if job.get_script() != null else "?", str(job.get("target")), _gtime(), friend.position.x, friend.position.y, _trace_inner(job)])
		var rec: Array = _job_starts.get(d, [])
		rec.append({"t": _t_run, "strikes": ai.strikes})
		var recent: Array = rec.filter(func(r) -> bool: return _t_run - float(r["t"]) < 60.0)
		_job_starts[d] = recent
		if recent.size() > 5 and int(recent[-1]["strikes"]) == int(recent[0]["strikes"]):
			flag("jobs", "restart:" + d, "the job '%s' was started %d times in a minute without a single strike" % [d, recent.size()])
	# idle with work available
	var idle_ok: bool = friend.state in [friend.State.IDLE, friend.State.WALKING, friend.State.ORDERED, friend.State.FOLLOWING]
	var msg_fresh: bool = ai.fail_text != "" and Time.get_ticks_msec() / 1000.0 < ai.fail_until
	# (a Frightened one is meant to idle)
	if idle_ok and job == null and not friend.fear.active and friend.orders.stance == friend.Orders.Stance.FREE and not friend.orders.roles.is_empty() and not _asleep_or_hidden_ok() and friend.hunger.value > 40.0 and friend.rest.value > 25.0 and clock.is_daytime():
		var avail: String = _work_available()
		if avail != "" and not msg_fresh and ai.carrying.is_empty() and ai.tools.held == &"":
			_idle_for += 1.0
			if _idle_for >= 30.0:
				flag("jobs", "idle:" + avail, "he idles 30 s with work available (%s) and no message" % avail)
				_idle_for = 0.0
		else:
			_idle_for = 0.0
	else:
		_idle_for = 0.0
	# a message that is not the real reason
	if msg_fresh:
		_check_message(ai)

func _work_available() -> String:
	var tree: SceneTree = get_tree()
	for role in friend.orders.roles:
		match role:
			&"lumberjack":
				for t in tree.get_nodes_in_group("trees"):
					if (t.is_standing() or t.is_felled()) and t.claimed_by == null and t.global_position.distance_to(friend.position) <= 230.0 and not friend.order_ai.is_skipped(t):
						if friend.order_ai.tools.source_for(&"axe")["type"] != "none" or friend.order_ai.tools.held == &"axe":
							return "lumberjack: a tree"
			&"sawyer":
				for p in tree.get_nodes_in_group("pit_saws"):
					if p.is_built() and p.state == p.State.EMPTY and not load("res://scripts/logistics.gd").loose_logs(tree).is_empty():
						return "sawyer: a log for the pit saw"
			&"builder":
				for b in load("res://scripts/logistics.gd").blueprints(tree):
					if b.is_supplied() and b.claimed_by == null and not friend.order_ai.is_skipped(b) and friend.order_ai.tools.source_for(&"hammer")["type"] != "none":
						return "builder: a supplied blueprint"
			&"farmer":
				var m: Node2D = load("res://scripts/plot_manager.gd").get_for(tree)
				for c in m.farm_cells.keys():
					var need: StringName = load("res://scripts/farm_jobs.gd").cell_need(m, c)
					if need == &"harvest" or need == &"till":
						var item: StringName = load("res://scripts/farm_jobs.gd").ITEM_OF[need]
						if friend.order_ai.tools.source_for(item)["type"] != "none" and not m.is_claimed(c) and not load("res://scripts/farm_jobs.gd").skipped(friend.order_ai, c) and not load("res://scripts/farm_jobs.gd").skipped(friend.order_ai, need):
							return "farmer: a cell to " + String(need)
			&"smith":
				var fg = kit.get("forge")
				var sj = load("res://scripts/smith_jobs.gd")
				if fg != null and is_instance_valid(fg) and not fg.is_busy() and fg.repair_block() == "" and not sj.skipped(friend.order_ai, sj.KEY_REPAIR) and not sj.worst_tool(friend).is_empty():
					return "smith: a worn tool to mend"
			&"cook":
				var t: Dictionary = load("res://scripts/cook_jobs.gd").tally(tree)
				if int(t["stone_bread"]) > 0 or int(t["board_dough"]) > 0:
					return "cook: bread or dough waiting"
	return ""

var _msg_pending: Dictionary = {}
func _check_message(ai) -> void:
	var text: String = ai.fail_text
	var tree: SceneTree = get_tree()
	# (a tool message is judged once, when it is new and still on his hover line: with several colonists the one axe is lent out and comes back, so the message is right when it
	# is said and may be out of date a few seconds later)
	if (text.begins_with("No ") and text.ends_with(" available.") or (text.begins_with("No ") and text.contains(" in the toolbox."))) and ai.fail_until != _tool_msg_until and _now_ai(ai) < ai.fail_until:
		_tool_msg_until = ai.fail_until
		var kind_s: String = text.substr(3).split(" ")[0]
		var kind: StringName = StringName(kind_s.replace(" ", "_"))
		if ["axe", "hammer", "shovel", "hoe", "sickle"].has(kind_s) and ai.tools.source_for(kind)["type"] != "none":
			# (settlers arrive with roles now, so several colonists share the one tool: the message is right while another colonist has it out, and may be out of date a moment
			# after it is said. It is only a problem when nobody else holds the tool and it is still to be had a few seconds later.)
			var elsewhere: bool = false
			for other in colony.colonists:
				if is_instance_valid(other) and other.order_ai != ai and other.order_ai.tools.held == kind:
					elsewhere = true
			if player != null and "held_tool" in player and player.held_tool == kind:
				elsewhere = true
			if not elsewhere:
				_msg_pending = {"text": text, "kind": kind, "ai": ai, "at": _t_run}
	# the message of a moment ago is judged again a few seconds later: if the tool is still to be had and nobody has it, he was wrong
	if not _msg_pending.is_empty() and _t_run - float(_msg_pending["at"]) >= 3.0:
		var pend: Dictionary = _msg_pending
		_msg_pending = {}
		var pai = pend["ai"]
		if is_instance_valid(pai.c) and pai.tools.source_for(pend["kind"])["type"] != "none" and pai.fail_text == pend["text"] and _now_ai(pai) < pai.fail_until:
			var held_elsewhere: bool = false
			for other2 in colony.colonists:
				if is_instance_valid(other2) and other2.order_ai != pai and other2.order_ai.tools.held == pend["kind"]:
					held_elsewhere = true
			if not held_elsewhere:
				flag("jobs", "msg:" + String(pend["text"]), "he says '%s' but the %s can be had (%s)" % [pend["text"], String(pend["kind"]), pai.tools.source_for(pend["kind"])["type"]])
	if text == "Hands full" and ai.hands.is_empty():
		flag("jobs", "msg:hands", "he says 'Hands full' with empty hands")
	if text == "No wheat":
		var t: Dictionary = load("res://scripts/cook_jobs.gd").tally(tree)
		if int(t["wheat"]) > 0:
			flag("jobs", "msg:wheat", "he says 'No wheat' but %d sheaves are about" % int(t["wheat"]))
	# 'Nowhere to store it.' stays on the hover line for 10 s whatever job he starts after it: judged once, when it is new, against everything he could have been
	# trying to store (a plank, a loose item, a log): it is wrong only when every one of them has a place.
	if text == "Nowhere to store it." and ai.fail_until != _msg_until and _now_ai(ai) < ai.fail_until:
		_msg_until = ai.fail_until
		var Logistics = load("res://scripts/logistics.gd")
		var homeless: bool = false
		if not Logistics.free_piles(tree).is_empty() and Logistics.plank_destination(tree, friend.position).is_empty():
			homeless = true
		if not Logistics.loose_logs(tree).is_empty() and Logistics.log_destination(tree, friend.position, true).is_empty():
			homeless = true
		for item in Logistics.crate_items(tree):
			if Logistics.item_destination(tree, item.kind, friend.position).is_empty():
				homeless = true
		if not homeless:
			flag("jobs", "msg:storage", "he says 'Nowhere to store it.' but every plank, item and log about has a place (job '%s')" % (ai.work_job.describe() if ai.work_job != null else "-"))

func _now_ai(ai) -> float:
	return ai._now()

func _check_needs() -> void:
	var tree: SceneTree = get_tree()
	var s = friend.State
	if friend.hunger.value <= 0.5:
		if _hunger_zero_since < 0.0:
			_hunger_zero_since = _t_run
		var food: bool = false
		for b in tree.get_nodes_in_group("berry_bushes"):
			if b.is_ripe():
				food = true
		for c in tree.get_nodes_in_group("crates"):
			if c.has_food():
				food = true
		if food and _t_run - _hunger_zero_since > 6.0 and not (friend.state in [s.TO_BUSH, s.EATING, s.TO_CRATE, s.EATING_CRATE]):
			flag("needs", "hunger zero", "hunger is 0 for %d s with food about and he is not eating" % int(_t_run - _hunger_zero_since))
	else:
		_hunger_zero_since = -1.0
	if friend.rest.value <= 0.5:
		if _rest_zero_since < 0.0:
			_rest_zero_since = _t_run
		# (Starving, food comes before bed, and a meal he set out for is finished even when his energy ran out meanwhile: eating is allowed for 90 s.)
		var eating: bool = friend.state in [s.TO_BUSH, s.EATING, s.TO_CRATE, s.EATING_CRATE] and _t_run - _rest_zero_since <= 90.0
		# (winding down - leaving the mine, or sleepy with a thing to put away - may take its 75 s, but only while he is getting somewhere: at energy 0 he walks at a fifth of his speed and
		# the toolbox can be half the island away. Standing, or going to and fro on one spot, is the problem.)
		if _wind_from == Vector2.INF or _t_run - _wind_from_at >= 6.0:
			_wind_moving = _wind_from == Vector2.INF or friend.position.distance_to(_wind_from) > 20.0
			_wind_from = friend.position
			_wind_from_at = _t_run
		var winding_down: bool = (friend.order_ai.mine_needs or friend.order_ai.sleepy) and _wind_moving and _t_run - _rest_zero_since <= 75.0
		if _t_run - _rest_zero_since > 12.0 and not eating and not winding_down and not _asleep_or_hidden_ok() and friend.state != s.TO_BED and friend.state != s.RETURNING and friend.state != s.TO_SLEEP_SPOT:
			flag("needs", "rest zero", "energy is 0 for %d s and he is not sleeping or on his way to bed (sleepy wind-down %s, %d s into it; job '%s', held '%s')" % [int(_t_run - _rest_zero_since), friend.order_ai.sleepy, int(friend.order_ai._sleepy_time), friend.order_ai.work_job.describe() if friend.order_ai.work_job != null else "-", friend.order_ai.tools.held])
	else:
		_rest_zero_since = -1.0
		_wind_from = Vector2.INF

# The placement rule at the edge of the map (once per world): the spot in front of a new building is a cell inside the map, else red with 'Too close to the edge.'.
func _check_edge_rule() -> void:
	var bm: Node = world.get_node_or_null("BuildMode") if world != null else null
	if bm == null:
		return
	if OS.get_environment("BB_TRACE") != "":
		_note("edge rule: %d building types" % bm.building_types.size())
	# (the map is an island: the coast is the edge; the front spot of every building must be a cell clear of the ocean and of the old map edge, and nothing is built in or beside the ocean)
	var shore_texts: Array = ["Too close to the edge.", "Too close to the shore.", "Can't build on water.", "Something is in the way."]
	var coast: Array = []
	var inland := Vector2i(-9999, -9999)
	for y in WaterMap.rows:
		for x in WaterMap.cols:
			var c := Vector2i(x, y) + WaterMap.origin
			if WaterMap.kind_at_tile(c) != WaterMap.LAND:
				continue
			if WaterMap.cell_near_ocean(c, 1):
				coast.append(c)
			elif inland.x < -9000 and not WaterMap.cell_near_ocean(c, 4) and c.x > 8 and c.y > 6:
				inland = c
	for type in bm.building_types:
		if type.indoor_only:
			continue
		for c in coast.slice(0, 80, 4):
			var r: Dictionary = bm.check_outdoor(type, Vector2((c.x + 0.5) * 32.0, (c.y + 1.0) * 32.0), false)
			if r["ok"]:
				flag("ui", "coast rule:" + type.type_name, "a %s at the coast cell %s is placed green (%s)" % [type.type_name, str(c), r["text"]])
		# the old edges of the map, wherever the land reaches them: refused with a reason
		for at in [Vector2(320, 590), Vector2(30, 300), Vector2(620, 300), Vector2(320, 40)]:
			var e: Dictionary = bm.check_outdoor(type, at, false)
			if e["ok"] or not shore_texts.has(e["text"]):
				flag("ui", "edge rule:" + type.type_name + str(at), "a %s at the map edge %s is '%s' (%s)" % [type.type_name, str(at), "ok" if e["ok"] else "red", e["text"]])
		# a place well inland is never refused for the edge or the shore
		if inland.x > -9000:
			var inl: Dictionary = bm.check_outdoor(type, Vector2((inland.x + 0.5) * 32.0, (inland.y + 1.0) * 32.0), false)
			if inl["text"] == "Too close to the edge." or inl["text"] == "Too close to the shore.":
				flag("ui", "edge rule inland:" + type.type_name, "a %s well inland at %s is refused as '%s'" % [type.type_name, str(inland), inl["text"]])

func _check_ui(ai) -> void:
	# a reason on his hover line that was given on a job other than the one he is on (it goes when a different job starts)
	if ai.fail_text != "" and _now_ai(ai) < ai.fail_until and ai.work_job != null and ai.fail_for != ai.work_job.get_instance_id() and friend.hover_note().contains(ai.fail_text):
		flag("ui", "stale reason:" + ai.fail_text, "the hover line still says '%s' while he is on '%s', a different job" % [ai.fail_text, ai.work_job.describe()])
	# a status that names a job he is not doing
	var verbs: Array = ["Chopping", "Delimbing", "Hauling", "Hammering", "Digging", "Sowing", "Tilling", "Watering", "Harvesting", "Grinding", "Making dough", "Lighting", "Taking the bread", "Bringing", "Sawing", "Carrying", "Putting"]
	var shown: String = friend.status_text()
	if friend.state == friend.State.ORDERED and ai.work_job == null and ai.assist_cook == null and ai.job.is_empty() and friend._select_left <= 0.0 and not friend._select_pending:
		var named: bool = false
		for v in verbs:
			if shown.begins_with(v):
				named = true
		if named:
			if _stale_status_since < 0.0:
				_stale_status_since = _t_run
			elif _t_run - _stale_status_since > 4.0:
				flag("ui", "stale status", "the status says '%s' but he has no job" % shown)
		else:
			_stale_status_since = -1.0
	else:
		_stale_status_since = -1.0
	if friend.state == friend.State.ORDERED and ai.work_job != null and (shown == "Waiting" or shown == "Free time" or shown == "Resting"):
		_status_bad += 1
		if _status_bad >= 4:
			flag("ui", "status vs job", "the status says '%s' while his job is '%s'" % [shown, ai.work_job.describe()])
	else:
		_status_bad = 0
	if _asleep_or_hidden_ok() and friend.state != friend.State.ENTERING and not (shown in ["Resting", "Sleeping outside, no free bed"]):
		flag("ui", "asleep status", "he is asleep (%s) but the status says '%s'" % [friend.State.keys()[friend.state], shown])
	# the panel text must be the status
	if friend.orders_panel != null and friend.orders_panel.is_open and is_instance_valid(friend.orders_panel._status):
		if not friend.orders_panel._status.text.begins_with(shown) and friend.orders_panel._status.text != "":
			_panel_bad += 1
			if _panel_bad >= 3:
				flag("ui", "panel status", "the Orders panel shows '%s' but he is '%s'" % [friend.orders_panel._status.text, shown])
		else:
			_panel_bad = 0
	# leftover designation icons: a mark whose target is gone or done, found by the manager's own sweep
	var mode: Node = get_tree().get_first_node_in_group("designation_mode")
	if mode != null and mode.swept_total > _swept_prev:
		flag("ui", "stale mark swept", "the designation sweep had to remove %d stale mark(s)" % (mode.swept_total - _swept_prev))
		_swept_prev = mode.swept_total
	# panels that do not close: nothing open should be left open when no event holds one
	if not _panel_hold and ((friend.orders_panel != null and friend.orders_panel.is_open) or (box != null and is_instance_valid(box) and box.is_open)):
		_panel_left += 1
		if _panel_left >= 12:
			flag("ui", "panel left open", "a panel stayed open for %d s after the event that opened it" % _panel_left)
	else:
		_panel_left = 0

var _panel_bad: int = 0
var _panel_left: int = 0
var _panel_hold: bool = false

# --- Work for the roles ------------------------------------------------------------------------------------------------------------

var _play_roles: Array = []
var _morning_at: float = -1.0
var _carry_end_at: float = -1.0
var _event_n: int = 0
var _player_t: float = 0.0
var _pit_t: float = 0.0
var _panel_end_at: float = -1.0
var _placed_bps: Array = []

func _plots() -> Node2D:
	return load("res://scripts/plot_manager.gd").get_for(get_tree())

# Keeps enough work about for the roles in play, so a role never idles for want of anything to do.
func _supply() -> void:
	var tree: SceneTree = get_tree()
	var Logistics = load("res://scripts/logistics.gd")
	var here: Vector2 = _supply_here()
	_bb_forge_supply()
	await _bb_stone_supply()
	if _morning_at > 0.0 and _t_run >= _morning_at:
		_morning_at = -1.0
		_bb_set_time(clock.day, 0.2)
	if _play_roles.has(&"lumberjack"):
		var standing: int = tree.get_nodes_in_group("trees").filter(func(t) -> bool: return t.is_standing() and t.global_position.distance_to(here) < 230.0).size()
		for i in maxi(0, 4 - standing):
			var spot: Vector2 = _free(here + Vector2(rng.randf_range(-170.0, 170.0), rng.randf_range(-120.0, 120.0)), Vector2(34, 34))
			if Rect2(0, 0, 640, 640).has_point(spot) and not WaterMap.rect_near_ocean(Rect2(spot - Vector2(20, 20), Vector2(40, 40)), 1):
				var t: Node2D = load("res://scenes/Tree.tscn").instantiate()
				t.position = spot
				world.add_child(t)
	if _play_roles.has(&"sawyer") or _play_roles.has(&"hauler"):
		var logs: int = Logistics.loose_logs(tree).size()
		for i in maxi(0, 2 - logs):
			await clock._c7_log_tree(world, _free(here + Vector2(rng.randf_range(-120.0, 120.0), rng.randf_range(20.0, 100.0)), Vector2(34, 34)))
	if _play_roles.has(&"builder") or _play_roles.has(&"hauler"):
		if kit.has("storage") and is_instance_valid(kit["storage"]):
			if kit["storage"].planks_stored < 3:
				kit["storage"].add_planks(5)
		elif Logistics.free_piles(tree).is_empty():
			var pile = load("res://scripts/plank_piles.gd").spawn_pile(world, _free(here + Vector2(40, 60), Vector2(40, 30)), 3)
	if _play_roles.has(&"builder"):
		var open_bps: int = Logistics.blueprints(tree).filter(func(b) -> bool: return not b.is_finished()).size()
		if open_bps < 1:
			var bp = load("res://scenes/Building.tscn").instantiate()
			bp.building_type = load("res://assets/table_type.tres")
			bp.position = _free(here + Vector2(rng.randf_range(-90.0, 90.0), rng.randf_range(40.0, 110.0)), Vector2(50, 40))
			world.add_child(bp)
	if _play_roles.has(&"farmer"):
		_supply_field()
	if _play_roles.has(&"cook") and kit.has("kitchen"):
		var crate = kit["kitchen"]["crate"]
		if is_instance_valid(crate):
			if crate.count_of(&"wheat_sheaf") < 3:
				crate.add_item(&"wheat_sheaf", 6)
			if crate.count_of(&"flatbread") >= colony.bread_target:
				crate.take_item(&"flatbread", 2)
	if _play_roles.has(&"hauler") and kit.has("storage"):
		var Items = load("res://scripts/items.gd")
		var loose_items: int = tree.get_nodes_in_group("ground_items").filter(func(i) -> bool: return [&"wheat_sheaf", &"flour", &"flatbread"].has(i.kind) and not i.is_queued_for_deletion()).size()
		if loose_items < 2:
			Items.put(tree, world, &"wheat_sheaf", _free(here + Vector2(30, 40), Vector2(20, 20)), Rect2(0, 0, 640, 640))

func _supply_field() -> void:
	var m: Node2D = _plots()
	if m.farm_cells.is_empty():
		# the fresh start has no field: a small one beside the cabin
		for r in range(40, 220, 20):
			var origin: Vector2i = m.cell_of(_supply_here() + Vector2(r, r * 0.4))
			var ok: bool = true
			for dx in 3:
				for dy in 2:
					if m.can_farm(origin + Vector2i(dx, dy)) != "":
						ok = false
			if ok:
				for dx in 3:
					for dy in 2:
						m.set_farm(origin + Vector2i(dx, dy))
				break
	# the wheat ripens at once now and then (its own growth takes two game days)
	if not m.farm_cells.is_empty():
		var centre: Vector2 = m.cell_center(m.farm_cells.keys()[0])
		m.ripen_near(centre, 140.0)

# --- The scripted player ---------------------------------------------------------------------------------------------------------

func _script_player(kind: String, delta: float) -> void:
	_pit_t += delta
	if _pit_t >= 0.5:
		_pit_t = 0.0
		for pit in get_tree().get_nodes_in_group("pit_saws"):
			if pit.is_built() and pit.state == pit.State.LOADED and pit.is_waiting_here(friend):
				player.position = pit.global_position + Vector2(30, 30)
				pit.request_saw(player)
	if _panel_end_at > 0.0 and _t_run >= _panel_end_at:
		_panel_end_at = -1.0
		_panel_hold = false
		if friend.orders_panel != null and friend.orders_panel.is_open:
			friend.orders_panel.close()
		if box != null and is_instance_valid(box) and box.is_open:
			box.close()
	if _carry_end_at > 0.0 and _t_run >= _carry_end_at:
		_carry_end_at = -1.0
		if box != null and is_instance_valid(box) and box.carrier != null:
			box.carrier.escape()
	if kind == "mine" or kind == "stances" or kind == "miners":
		_script_panels(delta)
	_check_selection(delta)
	if kind == "miners":
		_script_miners(delta)
		return
	if kind == "mine":
		_script_mine(delta)
		return
	if kind == "chain":
		_script_chain(delta)
		return
	if kind != "stances":
		return
	_player_t += delta
	if _player_t < 1.5:
		return
	_player_t = 0.0
	_beside_friend(Vector2(18, 4))
	var WorkActions = load("res://scripts/work_actions.gd")
	match rng.randi() % 3:
		0:
			player.debug_hold(&"hoe")
			var m: Node2D = _plots()
			var cell: Vector2i = m.cell_of(friend.position + Vector2(rng.randf_range(-50.0, 50.0), rng.randf_range(12.0, 55.0)))
			player.plot_till(cell)
			if m.tilling.has(cell):
				player.plot_till(cell)
			player.hands.clear()
		1:
			var best: Node2D = null
			for t in get_tree().get_nodes_in_group("trees"):
				if t.is_standing() and t.claimed_by == null and (best == null or t.global_position.distance_to(friend.position) < best.global_position.distance_to(friend.position)):
					best = t
			if best != null and best.global_position.distance_to(friend.position) < 200.0:
				WorkActions.chop(get_tree(), best, &"chop", 1)
				player._note_work(&"chop", best)
		2:
			for b in load("res://scripts/logistics.gd").blueprints(get_tree()):
				if b.is_supplied() and not b.is_finished():
					WorkActions.hammer(get_tree(), b)
					player._note_work(&"hammer", b)
					break

# --- The events of the scenarios ---------------------------------------------------------------------------------------------------

func _drive(kind: String) -> void:
	_event_n += 1
	match kind:
		"switching":
			var pick: StringName = ROLES[rng.randi() % ROLES.size()]
			friend.orders.clear_work()
			friend.orders.toggle_role(pick)
			if rng.randf() < 0.4:
				var second: StringName = ROLES[rng.randi() % ROLES.size()]
				if second != pick:
					friend.orders.toggle_role(second)
			friend.orders_changed()
		"stances":
			friend.set_stance(rng.randi() % 4)
		"needs":
			_event_needs()
		"interruptions":
			await _event_interruption()
		"doors":
			await _event_doors()
		"twoperson":
			_event_twoperson()
		"ship":
			await _event_ship()
		"miners":
			await _event_miners()
		"fear":
			await _event_fear()

func _event_needs() -> void:
	var which: int = rng.randi() % 5
	if OS.get_environment("BB_TRACE") != "":
		_note("needs event %d at %s" % [which, clock.get_time_string() if clock.has_method("get_time_string") else str(clock.time_of_day)])
	match which:
		0:
			friend.hunger.value = rng.randf_range(12.0, 28.0)
		1:
			friend.rest.value = rng.randf_range(3.0, 12.0)
		2:
			_bb_set_time(clock.day, 0.72)
			_morning_at = _t_run + 70.0
		3:
			if player.state != player.State.SLEEPING:
				_beside_friend(Vector2(25, 10))
				player.rest.value = 25.0
				player._begin_sleep(clock.sleep_rate_outdoors(), "bugbash: the player sleeps")
		4:
			friend.hunger.value = rng.randf_range(8.0, 20.0)
			friend.rest.value = rng.randf_range(3.0, 12.0)

func _event_interruption() -> void:
	var tree: SceneTree = get_tree()
	var ai = friend.order_ai
	var Logistics = load("res://scripts/logistics.gd")
	match rng.randi() % 9:
		0:
			# the Orders panel opens and closes; Esc must close it (and not open the pause menu)
			_beside_friend(Vector2(20, 4))
			if friend.orders_panel != null and not friend.orders_panel.is_open and friend.talk_block_reason() == "":
				_panel_hold = true
				friend.orders_panel.open_for(player)
				await get_tree().create_timer(0.3).timeout
				var said: String = Ui.escape_pressed()
				if Ui.pause_menu != null and Ui.pause_menu.paused:
					flag("ui", "esc pause", "Esc opened the pause menu with the Orders panel open (escape_pressed said '%s')" % said)
					Ui.pause_menu_close()
				if friend.orders_panel.is_open:
					flag("ui", "panel not closed by esc", "the Orders panel did not close with Esc (escape_pressed said '%s')" % said)
					friend.orders_panel.close()
				_panel_hold = false
		1:
			if box != null and is_instance_valid(box) and not box.is_open:
				player.position = box.global_position + Vector2(0, 14)
				_panel_hold = true
				box.open_for(player)
				_panel_end_at = _t_run + 3.0
		2:
			var bp = load("res://scenes/Building.tscn").instantiate()
			bp.building_type = load("res://assets/table_type.tres")
			bp.position = _free(friend.position + Vector2(rng.randf_range(-70.0, 70.0), rng.randf_range(30.0, 90.0)), Vector2(50, 40))
			world.add_child(bp)
			_placed_bps.append(bp)
		3:
			for b in _placed_bps:
				if is_instance_valid(b) and b.has_method("can_cancel") and b.can_cancel():
					b.cancel()
					break
			_placed_bps = _placed_bps.filter(func(b) -> bool: return is_instance_valid(b))
		4:
			# mark and unmark designations
			var mode: Node = tree.get_first_node_in_group("designation_mode")
			var trees: Array = tree.get_nodes_in_group("trees").filter(func(t) -> bool: return t.is_standing() and t.global_position.distance_to(friend.position) < 220.0)
			if not trees.is_empty():
				var t: Node2D = trees[rng.randi() % trees.size()]
				mode.start(friend, &"chop")
				mode.apply_box(t.global_position + Vector2(0, -8), t.global_position + Vector2(0, -8), false)
				mode.finish()
				if rng.randf() < 0.5:
					mode.start(friend, &"chop")
					mode.apply_box(t.global_position + Vector2(0, -8), t.global_position + Vector2(0, -8), true)
					mode.finish()
		5:
			# delete the target he is walking to
			var job = ai.work_job
			if job != null and job.get("target") != null and is_instance_valid(job.get("target")) and not (job.target is Control) and job.target != friend:
				var tgt = job.target
				if tgt.is_in_group("trees") or tgt.is_in_group("buildings") or tgt.is_in_group("ground_items") or tgt.is_in_group("plank_piles"):
					for g in tgt.get_groups():
						tgt.remove_from_group(g)
					tgt.queue_free()
		6:
			# block his path with a new blueprint right in front of him
			var ahead: Vector2 = friend.position + Vector2(-14.0 if friend.flip_h else 14.0, 4.0)
			var bp2 = load("res://scenes/Building.tscn").instantiate()
			bp2.building_type = load("res://assets/table_type.tres")
			bp2.position = ahead
			world.add_child(bp2)
			_placed_bps.append(bp2)
		7:
			# the campfire goes
			for f in tree.get_nodes_in_group("campfires"):
				for g in f.get_groups():
					f.remove_from_group(g)
				f.queue_free()
				break
		8:
			# a bed goes
			for b in tree.get_nodes_in_group("beds"):
				for g in b.get_groups():
					b.remove_from_group(g)
				b.queue_free()
				break

func _event_doors() -> void:
	var tree: SceneTree = get_tree()
	var host = kit["house"] if kit.has("house") and is_instance_valid(kit["house"]) else friend.home
	if host == null or not is_instance_valid(host):
		return
	var room: Node2D = host.get_interior()
	var Logistics = load("res://scripts/logistics.gd")
	var open_in_room: int = Logistics.blueprints(tree).filter(func(b) -> bool: return not b.is_finished() and Logistics.room_of(tree, b.global_position) == room).size()
	if open_in_room < 1:
		clock._c9_bp_in(world, room, "res://assets/wooden_bed_type.tres", Vector2(rng.randf_range(30.0, 70.0), rng.randf_range(80.0, 110.0)))
	if Logistics.free_piles(tree).is_empty() and not kit.has("storage"):
		load("res://scripts/plank_piles.gd").spawn_pile(world, _free(friend.position + Vector2(40, 50), Vector2(40, 30)), 4)
	# things to carry into the storage crate through its door
	if kit.has("kitchen"):
		load("res://scripts/items.gd").put(tree, world, [&"flour", &"wheat_sheaf", &"flatbread"][rng.randi() % 3], _free(friend.position + Vector2(30, 40), Vector2(20, 20)), Rect2(0, 0, 640, 640))
	# the player walks in and out of the house now and then (he sees or does not see the room)
	if rng.randf() < 0.3 and player.inside_building == null:
		player.position = host.door_position()
		player.request_enter(host)

func _event_twoperson() -> void:
	match rng.randi() % 3:
		0:
			# the toolbox carry with the friend (he helps while his job is let go), ended a few seconds later
			if box != null and is_instance_valid(box) and box.carrier == null and player.state == player.State.FREE:
				player.position = box.global_position + Vector2(0, 14)
				player.hands.clear()
				var why: String = box.start_carry()
				if why == "":
					_carry_end_at = _t_run + rng.randf_range(6.0, 12.0)
		1:
			friend.set_stance(2 if friend.orders.stance == 0 else 0)
		2:
			# a log into the pit saw by the player himself (the pit is two-person: the friend helps)
			for pit in get_tree().get_nodes_in_group("pit_saws"):
				if pit.is_built() and pit.state == pit.State.EMPTY and rng.randf() < 0.7:
					pit.accept_log()

# --- The ship, the settlers and the registry -----------------------------------------------------------------------------------------------

var _ship_state_since: Dictionary = {}
var _settler_move: Dictionary = {}
var _left_names: Array = []
var _slept_arrivals: int = 0
var _sleeps_started: int = 0

# Scenario 8: a ship a day with short stays, three settlers already ashore (the friend and three: four, more come on the ships).
func _setup_ship() -> void:
	var ship = colony.ship
	ship.ship_interval_days = 1
	ship.first_ship_day = clock.day
	ship.slide_clock_seconds = 10.0
	ship.dock_days = 0.35
	ship.settler_gap_seconds = 1.5
	ship._initialised = true
	ship.next_arrival = clock.total_seconds() + 25.0
	for i in 5:
		colony.spawn_settler(SettlerData.random_background(rng), _ashore_spot() + Vector2(float(i) * 5.0 - 10.0, 0.0))

# Every second, for everybody: the registry against the world, the beds, the people on the move.
func _check_colony() -> void:
	var registry: Array = colony.colonists
	var group: Array = get_tree().get_nodes_in_group("colonists")
	for c in group:
		if not registry.has(c) and not c.is_queued_for_deletion() and not c.dead:
			flag("claims", "not in registry", "%s is in the colonists group but not in the colony's registry" % c.display_name)
	for c in registry:
		if not is_instance_valid(c):
			flag("claims", "registry freed", "the registry holds a freed colonist")
			continue
		if c.dead:
			flag("claims", "registry dead", "%s is dead but still in the registry" % c.display_name)
		if not c.is_in_group("colonists"):
			flag("claims", "registry not group", "%s is in the registry but not in the colonists group" % c.display_name)
		if registry.count(c) > 1:
			flag("claims", "registry twice", "%s is in the registry twice" % c.display_name)
	var names: Array = []
	for c in registry:
		if is_instance_valid(c):
			if names.has(c.display_name):
				flag("ui", "same name", "two colonists are called %s" % c.display_name)
			names.append(c.display_name)
	# beds (places in a house): one colonist per place, and only his own house lists him
	var seen_home: Dictionary = {}
	for b in get_tree().get_nodes_in_group("buildings"):
		if not ("residents" in b):
			continue
		if b.residents.size() > b.capacity:
			flag("claims", "bed overfull", "%d residents in a house with %d places" % [b.residents.size(), b.capacity])
		for r in b.residents:
			if not is_instance_valid(r) or r.dead or not registry.has(r):
				flag("claims", "bed of nobody", "a house lists a resident who is not a living colonist (%s)" % (r.display_name if is_instance_valid(r) else "freed"))
				continue
			if seen_home.has(r):
				flag("claims", "bed twice", "%s has a place in two houses" % r.display_name)
			seen_home[r] = b
			if r.home != b:
				flag("claims", "bed mismatch", "%s is listed in a house that is not his home" % r.display_name)
	for c in registry:
		if is_instance_valid(c) and c.home != null and is_instance_valid(c.home) and not c.home.residents.has(c):
			flag("claims", "home not listed", "%s has a home that does not list him" % c.display_name)
	# the settlers: seen, on the map, not frozen
	var vg = get_tree().get_first_node_in_group("colonist_view_guard")
	for c in registry:
		if not is_instance_valid(c) or c == friend or c.dead:
			continue
		if vg != null:
			var why: String = vg.problem(c)
			if why != "":
				flag("invisible", "settler view:" + why.split(" ")[0] + ":" + str(c.State.keys()[c.state]), "%s: %s" % [c.display_name, why])
		if not c.position.is_finite() or (not MAP.has_point(c.position) and not _in_interior(c.position)):
			flag("invisible", "settler outside map", "%s is outside the map at %s" % [c.display_name, str(c.position)])
		elif not _in_interior(c.position) and WaterMap.is_ocean(WaterMap.tile_of(c.position)):
			flag("invisible", "settler in the ocean", "%s is in the ocean at %s, state %s" % [c.display_name, str(c.position.round()), str(c.State.keys()[c.state])])
		var moving_states: Array = [c.State.WALKING, c.State.TO_BED, c.State.RETURNING, c.State.TO_BUSH, c.State.TO_CRATE, c.State.FOLLOWING, c.State.MOVING_IN]
		var key: String = "%s:%d" % [str(c.position.round()), c.state]
		var rec: Dictionary = _settler_move.get(c, {})
		if rec.get("key", "") != key:
			_settler_move[c] = {"key": key, "since": _t_run}
		elif (c.state in moving_states or (c.state == c.State.ORDERED and not c.order_ai.working and c.order_ai.boarding)) and _t_run - float(rec.get("since", _t_run)) > 60.0:
			flag("stuck", "settler frozen", "%s stands still at %s for %d s while %s (job '%s')" % [c.display_name, str(c.position.round()), int(_t_run - float(rec["since"])), str(c.State.keys()[c.state]), c.order_ai.work_job.describe() if c.order_ai.work_job != null else "-"])

# A colonist has left the colony (sailed home): he leaves nothing behind. (Dying goes the other way: the body keeps what he held.)
func _on_colonist_removed(c: Node, reason: String) -> void:
	_settler_move.erase(c)
	if reason != "left":
		return
	var problems: Array = []
	if c.order_ai.tools.held != &"":
		problems.append("a %s in his hands" % c.order_ai.tools.held)
	if not c.order_ai.carrying.is_empty():
		problems.append("%s carried" % str(c.order_ai.carrying.get("kind", &"")))
	if c.order_ai.dragger.is_dragging():
		problems.append("a log dragged")
	if c.order_ai.tools.reserving():
		problems.append("a tool reserved in a toolbox")
	if c.order_ai.work_job != null or c.order_ai.assist_cook != null:
		problems.append("a job in hand")
	if c.home != null:
		problems.append("a house still his")
	if c.bed != null:
		problems.append("a bed still reserved")
	for b in get_tree().get_nodes_in_group("buildings"):
		if "residents" in b and b.residents.has(c):
			problems.append("a place in a house")
	if get_tree().get_nodes_in_group("colonists").has(c):
		problems.append("still in the colonists group")
	# (the nodes he had claimed: a tree, a blueprint, a plot cell, a bed)
	for g in ["trees", "buildings", "beds", "crates", "pit_saws"]:
		for n in get_tree().get_nodes_in_group(g):
			if "claimed_by" in n and n.claimed_by == c:
				problems.append("a claim on a %s" % g)
	if not problems.is_empty():
		flag("claims" if problems.size() > 0 and not str(problems[0]).contains("his hands") else "items", "left behind:" + str(problems[0]).substr(0, 30), "%s sailed home leaving behind: %s" % [c.display_name, ", ".join(problems)])

# A ship stuck in one state, a letter that cannot be closed.
func _check_ship() -> void:
	var ship = colony.ship
	if ship == null or ship.ship == null:
		return
	if ship.state == ShipManager.State.DOCKED and not _ship_state_since.has("docked%d" % ship.ships_arrived):
		_ship_state_since["docked%d" % ship.ships_arrived] = true
		if OS.get_environment("BB_TRACE") != "":
			_note("ship %d docked: player state %s, letter waiting %s, offer %d" % [ship.ships_arrived, player.State.keys()[player.state], ship.letter_waiting, ship.offer])
	if ship.state == ShipManager.State.DOCKED and ship.letter_waiting and player.state == player.State.SLEEPING and not _ship_state_since.has("slept%d" % ship.ships_arrived):
		_ship_state_since["slept%d" % ship.ships_arrived] = true
		_slept_arrivals += 1
	var now: float = clock.total_seconds()
	var slide: float = ship.slide_clock_seconds
	var dock_len: float = clock.day_length * ship.dock_days
	var since: float = now - ship.arrived_at
	match ship.state:
		ShipManager.State.ARRIVING:
			if since > slide * 2.0 + 10.0:
				flag("stuck", "ship arriving", "the ship has been sliding in for %d clock-seconds" % int(since))
		ShipManager.State.DOCKED:
			if since > slide * 2.0 + dock_len + 20.0:
				flag("stuck", "ship docked", "the ship has been docked for %d clock-seconds (a stay is %d)" % [int(since - slide), int(dock_len)])
		ShipManager.State.DEPARTING:
			if since > slide * 3.0 + dock_len + 20.0:
				flag("stuck", "ship departing", "the ship has been sailing out for %d clock-seconds" % int(since - slide * 2.0 - dock_len))
		ShipManager.State.AWAY:
			if ship.ships_arrived > 0 and now > ship.next_arrival + 30.0 and ship.ship_interval_days > 0:
				flag("stuck", "ship late", "the ship is %d clock-seconds late" % int(now - ship.next_arrival))
	if ship.ship.visible:
		# (the hull's waterline, a few pixels inside it: the water under the laid gangplank is walkable while the ship is docked and counts as ocean)
		var wl: Vector2 = ship.ship.waterline_origin()
		var cell := Vector2i(floori(wl.x / 32.0), floori((wl.y - 8.0) / 32.0))
		if not WaterMap.is_ocean(cell) and not WaterMap.gangplank_cells.has(cell):
			flag("stuck", "ship over land", "the ship is at %s, not over the ocean (state %s)" % [str(wl.round()), ShipManager.State.keys()[ship.state]])
	if (ship.state == ShipManager.State.DOCKED and not ship.ship.visible) or (ship.state == ShipManager.State.AWAY and ship.ship.visible):
		flag("ui", "ship drawn", "the ship is %s in state %s" % ["drawn" if ship.ship.visible else "not drawn", ShipManager.State.keys()[ship.state]])
	if ship.reply_is_sent and ship.state == ShipManager.State.DOCKED and ship.reply < 0:
		flag("ui", "reply negative", "the reply is %d" % ship.reply)

# Scenario 8: one random event.
func _event_ship() -> void:
	var ship = colony.ship
	var people: Array = colony.colonists.filter(func(c) -> bool: return is_instance_valid(c) and c != friend and not c.dead)
	var which: int = rng.randi() % 8
	# (steered a little: a docked ship with no reply yet gets one; a ship about to come is slept through)
	if ship.can_reply() and rng.randf() < 0.6:
		which = 0
	elif int(ship.state) == ShipManager.State.AWAY and ship.next_arrival - clock.total_seconds() < 120.0 and player.state != player.State.SLEEPING and rng.randf() < 0.5:
		which = 4
	elif not people.is_empty() and rng.randf() < 0.08:
		which = 1
	match which:
		0:
			# a reply: any number from 0 to the offer (sometimes none is sent at all)
			if ship.can_reply():
				ship.set_reply(rng.randi_range(0, ship.offer))
				if rng.randf() < 0.8:
					ship.send_reply()
		1:
			# 'Send home' (and its cancelling): some of the time, so the colony does not empty at once
			if not people.is_empty() and rng.randf() < 0.55:
				var c = people[rng.randi() % people.size()]
				c.leave_ordered = not c.leave_ordered
		2:
			if not people.is_empty():
				var c2 = people[rng.randi() % people.size()]
				c2.orders.clear_work()
				c2.orders.toggle_role(ROLES[rng.randi() % ROLES.size()])
				c2.orders_changed()
		3:
			if not people.is_empty():
				var c3 = people[rng.randi() % people.size()]
				c3.hunger.value = rng.randf_range(5.0, 25.0)
				c3.rest.value = rng.randf_range(10.0, 60.0)
		4:
			# the player sleeps through the night (the sleep skip runs the clock) with the ship coming in the middle of it, or already in
			if player.state != player.State.SLEEPING:
				if int(ship.state) == ShipManager.State.AWAY:
					_bb_set_time(clock.day, 0.76)
					ship.next_arrival = clock.total_seconds() + rng.randf_range(30.0, 90.0)
				_beside_friend(Vector2(25, 10))
				player.rest.value = 15.0
				player._begin_sleep(clock.sleep_rate_outdoors(), "bugbash: the player sleeps")
				_sleeps_started += 1
				if OS.get_environment("BB_TRACE") != "":
					_note("player sleeps: state now %s, ship %s, arrival in %.0f clock-s, tod %.2f" % [player.State.keys()[player.state], ShipManager.State.keys()[ship.state], ship.next_arrival - clock.total_seconds(), clock.time_of_day])
		5:
			await _exercise_letter_panel()
		6:
			# the clock jumps (a sleep's worth) over whatever is about to happen
			if player.state != player.State.SLEEPING:
				_bb_set_time(clock.day, minf(0.97, clock.time_of_day + rng.randf_range(0.05, 0.2)))
		7:
			if not people.is_empty():
				var c4 = people[rng.randi() % people.size()]
				c4.set_stance(rng.randi() % 4)

# The camera follows the active character: he is in view, and inside a building the camera is on the room (not clamped away by the island's limits).
func _check_camera() -> void:
	if player == null or not is_instance_valid(player) or world == null:
		return
	var cam: Camera2D = world.get_node_or_null("Camera2D")
	if cam == null:
		return
	if player.transitioning or (player.state == player.State.SLEEPING and _sleep_fade_running()):
		return
	var view: Vector2 = cam.get_viewport_rect().size / cam.zoom
	var centre: Vector2 = cam.get_screen_center_position()
	var off: Vector2 = player.global_position - centre
	if absf(off.x) >= view.x * 0.5 or absf(off.y) >= view.y * 0.5:
		flag("ui", "camera off the player", "the camera looks at %s but the player is at %s (inside a building: %s, limits L%d R%d)" % [str(centre.round()), str(player.global_position.round()), player.inside_building != null, cam.limit_left, cam.limit_right])
	# (scenario 12 runs in a 480 x 270 window, where the map's edge clamps the camera outdoors as it should)
	elif centre.distance_to(cam.global_position) > 2.0 and not (_fear_kind and player.inside_building == null):
		flag("ui", "camera clamped", "the camera wants %s but a limit holds it at %s (player at %s, inside: %s)" % [str(cam.global_position.round()), str(centre.round()), str(player.global_position.round()), player.inside_building != null])

func _sleep_fade_running() -> bool:
	var skip: Node = get_tree().get_first_node_in_group("sleep_skip")
	return skip != null and skip.is_active()

# A colonist who wants the ship (docked) has a way to it: his path ends at the boarding point and never crosses the ocean.
func _check_ship_reach() -> void:
	var sm = colony.ship
	if sm == null or not sm.is_docked() or sm.landing == null or (sm.gangplank != null and not sm.gangplank.is_open()):
		return
	var board: Vector2 = sm.board_point()
	for c in colony.colonists:
		if not is_instance_valid(c) or c.dead or not c.wants_ship() or c.state == c.State.INSIDE:
			continue
		if _in_interior(c.position):
			continue
		var path: Array[Vector2] = c._path_to(board)
		var here: Vector2 = c.position
		var good: bool = true
		var bad_leg: String = ""
		for wp in path:
			if not WaterMap.line_clear(here, wp, 4.0):
				good = false
				bad_leg = "%s -> %s" % [str(here.round()), str(wp.round())]
			here = wp
		if path.is_empty() or here.distance_to(board) > 8.0:
			good = false
		if not good:
			flag("stuck", "no way to the ship", "%s wants the ship but his way to the boarding point %s from %s is blocked or crosses the ocean (%d waypoints %s, ends at %s, the leg that is not clear: %s)" % [c.display_name, str(board), str(c.position.round()), path.size(), str(path), str(here.round()), bad_leg])

# A Farmer who has sheaves in storage and no seed for more than a game day, with cells waiting to be sown.
var _seedless_since: float = -1.0
func _check_farm_seed() -> void:
	if friend == null or not is_instance_valid(friend):
		return
	var farmers: Array = []
	for c in colony.colonists:
		if is_instance_valid(c) and not c.dead and c.orders.has_role(&"farmer"):
			farmers.append(c)
	if farmers.is_empty():
		_seedless_since = -1.0
		return
	var lib = load("res://scripts/farm_jobs.gd")
	var tree: SceneTree = get_tree()
	var m: Node2D = lib.plots(tree)
	if m.farm_cells.is_empty() or lib.unsown_cells(tree) <= 0 or lib.sheaves_in_stock(tree) <= 0 or lib.seeds_in_stock(tree, farmers[0].order_ai) > 0:
		_seedless_since = -1.0
		return
	var now: float = clock.total_seconds()
	if _seedless_since < 0.0:
		_seedless_since = now
	elif now - _seedless_since > clock.day_length:
		flag("jobs", "farmer starved of seed", "a Farmer has had %d sheaves in storage and no seed for %d game seconds (%d cells to sow)" % [lib.sheaves_in_stock(tree), int(now - _seedless_since), lib.unsown_cells(tree)])
		_seedless_since = now

# WATER: no water was ever taken from a salt cell (every scoop is recorded by WaterMap.record_use), and nobody spends more than 90 s trying to fill a bucket (a colonist stuck on the
# way to the water).
var _filling_since: Dictionary = {}
var _salt_reported: int = 0
func _check_water() -> void:
	while _salt_reported < WaterMap.salt_uses.size():
		flag("items", "salt water used", String(WaterMap.salt_uses[_salt_reported]))
		_salt_reported += 1
	var now: float = _t_run
	var alive: Dictionary = {}
	for c in colony.colonists:
		if not is_instance_valid(c) or c.dead:
			continue
		var job = c.order_ai.work_job
		var key: int = c.get_instance_id()
		if job != null and "phase" in job and String(job.phase) == "fill":
			alive[key] = true
			if not _filling_since.has(key):
				_filling_since[key] = now
			elif now - float(_filling_since[key]) > 90.0:
				flag("stuck", "cannot reach the water", "%s has been going to fill his bucket for %d s (at %s, fresh water near: %s)" % [c.display_name, int(now - float(_filling_since[key])), str(c.position.round()), str(WaterMap.find_fresh_water_near(c.position))])
				_filling_since[key] = now
	for k in _filling_since.keys():
		if not alive.has(k):
			_filling_since.erase(k)

# A person reading the letter that opened by itself when the ship docked: after a second or so he writes a reply (mostly) and sends it, or just
# closes it with Esc. While it is open the game must stand still (the clock, the ship's dock timer): that is checked here too.
# (the bug-bash itself jumps the clock now and then: that is not the game moving under an open letter)
func _bb_set_time(d: int, t: float) -> void:
	clock.set_time(d, t)
	_reading_clock = clock.total_seconds()

var _reading_for: float = 0.0
var _reading_clock: float = 0.0
var _reading_arrival: float = 0.0
var _letters_read: int = 0
var _just_closed: bool = false
func _read_letter_tick(delta: float) -> void:
	var hud_ship: Node = get_tree().get_first_node_in_group("ship_hud")
	if hud_ship == null or not is_instance_valid(hud_ship.panel):
		return
	var panel = hud_ship.panel
	if not panel.is_open:
		_reading_for = 0.0
		if _just_closed:
			_just_closed = false
			if get_tree().paused and not (Ui.pause_menu != null and Ui.pause_menu.paused):
				flag("ui", "stays paused", "the letter is closed and the game is still stopped")
		return
	if _reading_for <= 0.0:
		_reading_clock = clock.total_seconds()
		_reading_arrival = colony.ship.arrived_at
	_reading_for += delta
	if absf(clock.total_seconds() - _reading_clock) > 0.25:
		flag("ui", "game moved while reading", "the clock moved %.2f s while the letter was open" % (clock.total_seconds() - _reading_clock))
		_reading_clock = clock.total_seconds()
	if not get_tree().paused:
		flag("ui", "letter open, not paused", "the letter is open and the game is not stopped")
	if _reading_for < 1.0:
		return
	_reading_for = 0.0
	_letters_read += 1
	var ship = colony.ship
	if ship.can_reply() and rng.randf() < 0.7:
		ship.set_reply(rng.randi_range(0, ship.offer))
		if panel._send != null and not panel._send.disabled:
			panel._send.pressed.emit()
		if panel.is_open:
			flag("ui", "send keeps the letter open", "Send did not close the letter")
			panel.close()
	else:
		Ui.escape_pressed()
		if panel.is_open:
			panel.close()
	_just_closed = true

# The letter panel: opened by the Letters button, closed with Esc (never the pause menu) and with the X.
func _exercise_letter_panel() -> void:
	var hud_ship: Node = get_tree().get_first_node_in_group("ship_hud")
	if hud_ship == null:
		return
	var panel = hud_ship.panel
	if hud_ship.ship.letters.is_empty():
		return
	if not panel.is_open:
		hud_ship._on_letters_pressed()
		await get_tree().process_frame
		if not panel.is_open:
			flag("ui", "letter will not open", "the Letters button did not open the letter panel")
			return
	await get_tree().create_timer(0.3).timeout
	var paused_before: bool = Ui.pause_menu != null and Ui.pause_menu.paused
	Ui.escape_pressed()
	await get_tree().process_frame
	if panel.is_open:
		# (a second Esc, as a person would, and then the X)
		Ui.escape_pressed()
		await get_tree().process_frame
	if panel.is_open:
		var closer: Button = panel._root.find_child("Close", true, false) if panel._root != null else null
		if closer != null:
			closer.pressed.emit()
			await get_tree().process_frame
		if panel.is_open:
			flag("ui", "letter cannot be closed", "the letter panel stays open after Esc twice and its X")
	if not paused_before and Ui.pause_menu != null and Ui.pause_menu.paused:
		flag("ui", "esc paused", "Esc with the letter up opened the pause menu")
		Ui.pause_menu.resume()

# --- Tool wear, the Forge and the Smith --------------------------------------------------------------------------------------------------

var _repairs: int = 0
var _made_events: int = 0
var _mend_events: int = 0
var _ingot_base: int = 0
var _ingots_added: int = 0
var _forge_used0: int = 0
# What the forges had smelted when the run began (the ingot and ore balances count only what the smelting added or used since).
const ForgeScriptRef = preload("res://scripts/forge.gd")
var _smelt0: Dictionary = {}
var _ship_supplied0: int = 0
var _dur_prev: Dictionary = {}
var _dur_events_prev: int = 0
var _worn_wait_since: float = -1.0
var _smith_since: float = -1.0
var _smith_repairs_seen: int = 0

# A forge for the run: it counts what it mends and makes (a made tool is a new one, not a duplicate).
func _bb_forge(near: Vector2) -> Node2D:
	var f = load("res://scenes/Forge.tscn").instantiate()
	f.building_type = load("res://assets/forge_type.tres")
	f.position = _free(near, Vector2(70, 50))
	world.add_child(f)
	f.set_meta(&"bb_made", true)
	_bb_connect(f)
	kit["forge"] = f
	return f

# The signals of a forge (the bug-bash's own, or one the Builder built from a blueprint).
func _bb_connect(f: Node2D) -> void:
	if f.has_meta(&"bb_connected"):
		return
	f.set_meta(&"bb_connected", true)
	f.repaired.connect(func(_who, _kind) -> void: _repairs += 1)
	f.made.connect(func(kind) -> void:
		_made_events += 1
		if _item_base.has(kind):
			_item_base[kind] = int(_item_base[kind]) + 1
		_check_finished_tool(f, kind))

# Every 25 s: with a Smith in the run, a forge with iron and fuel by it and a few worn tools in the box for him to mend; without one, the scripted player makes the worn
# tools good again (as if he stood at the forge), so the other roles keep their tools.
func _bb_forge_supply() -> void:
	var smith_on: bool = _play_roles.has(&"smith")
	if smith_on and not (kit.has("forge") and is_instance_valid(kit["forge"])):
		_bb_forge(_supply_here() + Vector2(70, 40))
	var forge = kit.get("forge")
	if smith_on and forge != null and is_instance_valid(forge):
		var Items = load("res://scripts/items.gd")
		if forge.stock(&"iron_ingot") < 4:
			for i in 3:
				Items.spawn(&"iron_ingot", world, forge.position + Vector2(-30 + i * 9, 20))
			_ingots_added += 3
		# the Smith's queue: now and then a tool to make (its planks lie by the forge), and the toggle flipped at random
		if forge.stock(&"plank") < 3:
			load("res://scripts/plank_piles.gd").spawn_pile(world, forge.position + Vector2(34, 26), 3)
		if forge.queue.is_empty() and rng.randf() < 0.5:
			forge.queue_add(forge.RECIPE_ORDER[rng.randi() % forge.RECIPE_ORDER.size()], 1 + rng.randi() % 2)
		if rng.randf() < 0.25:
			forge.queue_first = not forge.queue_first
		if forge.stock(&"branch") < 4:
			for i in 4:
				Items.spawn(&"branch", world, forge.position + Vector2(-30 + i * 9, 34))
		if box != null and is_instance_valid(box):
			var worn: int = 0
			for e in box.contents:
				if ToolWear.tracks(e["kind"]) and ToolWear.smith_wants(e["kind"], int(e["dur"])):
					worn += 1
			if worn < 2:
				var candidates: Array = box.contents.filter(func(e) -> bool: return ToolWear.tracks(e["kind"]) and ToolWear.fraction(e["kind"], int(e["dur"])) > 0.5)
				if not candidates.is_empty():
					var e: Dictionary = candidates[rng.randi() % candidates.size()]
					e["dur"] = int(float(ToolWear.max_of(e["kind"])) * rng.randf_range(0.05, 0.45))
	elif box != null and is_instance_valid(box):
		for e in box.contents:
			if ToolWear.tracks(e["kind"]) and ToolWear.needs_repair(e["kind"], int(e["dur"])):
				e["dur"] = ToolWear.max_of(e["kind"])
				_mend_events += 1

# Every tool that wears, by kind: the durability of each one (in a box, lying, in a colonist's hands, in the player's).
func _tool_durs() -> Dictionary:
	var out: Dictionary = {}
	for k in ToolWear.cfg().max_durability.keys():
		out[k] = []
	for tb in get_tree().get_nodes_in_group("toolboxes"):
		for e in tb.contents:
			if out.has(e["kind"]):
				for i in int(e.get("count", 1)):
					out[e["kind"]].append(ToolWear.norm(e["kind"], int(e["dur"])))
	for g in ["hammers", "shovels", "axes"]:
		var kind: StringName = {"hammers": &"hammer", "shovels": &"shovel", "axes": &"axe"}[g]
		for n in get_tree().get_nodes_in_group(g):
			if not n.is_queued_for_deletion():
				out[kind].append(ToolWear.norm(kind, n.durability))
	for it in get_tree().get_nodes_in_group("ground_items"):
		if out.has(it.kind) and not it.is_queued_for_deletion():
			out[it.kind].append(ToolWear.norm(it.kind, it.durability))
	for c in colony.colonists:
		if is_instance_valid(c) and out.has(c.order_ai.tools.held):
			out[c.order_ai.tools.held].append(ToolWear.norm(c.order_ai.tools.held, c.order_ai.hands.durability))
	if player != null and out.has(player.held_tool):
		out[player.held_tool].append(ToolWear.norm(player.held_tool, player.hands.durability))
	return out

func _count_ingots() -> int:
	var n: int = 0
	for it in get_tree().get_nodes_in_group("ground_items"):
		if it.kind == &"iron_ingot" and not it.is_queued_for_deletion():
			n += 1
	for crate in get_tree().get_nodes_in_group("crates"):
		n += crate.count_of(&"iron_ingot")
	for c in colony.colonists:
		if is_instance_valid(c) and c.order_ai.hands.kind == &"iron_ingot":
			n += 1
	if player != null and player.held_tool == &"iron_ingot":
		n += 1
	return n

func _reset_tool_checks() -> void:
	_loose_seen.clear()
	var Forge = load("res://scripts/forge.gd")
	_ingot_base = _count_ingots()
	_ingots_added = 0
	_forge_used0 = Forge.ingots_used_total
	_smelt0 = {"ingot_made": Forge.ingots_made_total, "ore_used": Forge.ore_used_total, "fuel_used": Forge.fuel_used_total}
	var sh = colony.ship if colony != null else null
	_ship_supplied0 = int(sh.supplies_total) if sh != null else 0
	_dur_prev = _tool_durs()
	_dur_events_prev = _repairs + _made_events + _mend_events
	_stone_base = _count_stones()
	_stone_made0 = LargeStone.made_total
	_stone_used0 = LargeStone.used_total
	_stone_events = 0
	_stones_added = 0
	_stones_quarried = 0
	_hover_t = 0.0
	_worn_wait_since = -1.0
	_smith_since = -1.0
	_smith_repairs_seen = _repairs

func _check_tools() -> void:
	var Forge = load("res://scripts/forge.gd")
	# a tool lost or duplicated is the count check above; here the durability: it only goes down by itself, and goes up only by a repair, a making or the scripted player's mending
	var now: Dictionary = _tool_durs()
	var events: int = _repairs + _made_events + _mend_events
	for k in now.keys():
		var prev: Array = _dur_prev.get(k, [])
		var a: Array = now[k]
		if events == _dur_events_prev and a.size() == prev.size():
			var sum_now: int = 0
			var sum_prev: int = 0
			for d in a:
				sum_now += int(d)
			for d in prev:
				sum_prev += int(d)
			if sum_now > sum_prev:
				flag("items", "durability up:" + str(k), "the %s's durability rose from %d to %d (sum over all of them) with no repair, making or mending to explain it: %s -> %s" % [k, sum_prev, sum_now, str(prev), str(a)])
		for d in a:
			if int(d) < 0 or int(d) > ToolWear.max_of(k):
				flag("items", "durability range:" + str(k), "a %s has the durability %d (0 to %d)" % [k, int(d), ToolWear.max_of(k)])
	_dur_prev = now
	_dur_events_prev = events
	# iron: what is in the world changes only by the forge's use, a ship's supplies and the bug-bash's own
	var sh = colony.ship
	var shipped: int = (int(sh.supplies_total) if sh != null else 0) - _ship_supplied0
	var expected: int = _ingot_base + shipped + _ingots_added - (Forge.ingots_used_total - _forge_used0) + (Forge.ingots_made_total - _smelt0.get("ingot_made", 0))
	var ingots: int = _count_ingots()
	if ingots != expected:
		flag("items", "ingots:%d>%d" % [expected, ingots], "the iron ingots in the world are %d, but the start (%d) + the ships' supplies (%d) + the bug-bash's (%d) - what the forges used (%d) is %d" % [ingots, _ingot_base, shipped, _ingots_added, Forge.ingots_used_total - _forge_used0, expected])
		_ingot_base += ingots - expected
	# a colonist stuck with only worn tools
	var ai = friend.order_ai
	var waiting: bool = ai.fail_text.begins_with("No usable ") and ai.reason_is_stale() == false and _now_ai(ai) < ai.fail_until and not friend.is_asleep() and friend.state != friend.State.INSIDE
	if waiting:
		if _worn_wait_since < 0.0:
			_worn_wait_since = _t_run
		elif _t_run - _worn_wait_since > 150.0:
			flag("jobs", "only worn tools", "he has said '%s' for %d s: only worn tools are left and nobody mends them (forge %s, ingots %d)" % [ai.fail_text, int(_t_run - _worn_wait_since), str(kit.has("forge")), _count_ingots()])
			_worn_wait_since = _t_run
	else:
		_worn_wait_since = -1.0
	# a Smith loop with no progress
	var forge = kit.get("forge")
	var sj = load("res://scripts/smith_jobs.gd")
	var first_smith: bool = not friend.orders.roles.is_empty() and friend.orders.roles[0] == &"smith" and friend.orders.stance == friend.Orders.Stance.FREE
	if first_smith and forge != null and is_instance_valid(forge) and not sj.worst_tool(friend).is_empty() and forge.repair_block() == "" and not forge.is_busy() and not friend.is_asleep() and friend.state != friend.State.INSIDE:
		if _repairs != _smith_repairs_seen or _smith_since < 0.0:
			_smith_repairs_seen = _repairs
			_smith_since = _t_run
		elif _t_run - _smith_since > 150.0:
			flag("jobs", "smith no progress", "the Smith has a worn tool to mend, iron and fuel and a free forge, and has mended nothing for %d s (job '%s', held '%s', hover '%s')" % [int(_t_run - _smith_since), ai.work_job.describe() if ai.work_job != null else "-", ai.tools.held, ai.fail_text])
			_smith_since = _t_run
	else:
		_smith_since = -1.0
		_smith_repairs_seen = _repairs

# --- Boulders, large stones, finished tools, the inside hover, the gangplank --------------------------------------------------------------

var _stone_base: int = 0
var _stones_added: int = 0
var _stones_quarried: int = 0
var _hover_t: float = 0.0
var _gang_flagged: bool = false

# Every large stone in the world (not freed): lying, dragged or in the yard.
func _count_stones() -> int:
	var n: int = 0
	for st in get_tree().get_nodes_in_group("large_stones"):
		if not st.is_queued_for_deletion():
			n += 1
	return n

# The stones the blueprints and the finished Forges have taken in (used up): a blueprint's delivered ones, a Forge built from a blueprint its whole cost.
# Stones made (quarried, refunded, spawned by the bug-bash) and used up (LargeStone.made_total / used_total, counted at the moment it happens: no sampling race).
var _stone_made0: int = 0
var _stone_used0: int = 0

func _stones_used() -> int:
	return LargeStone.used_total - _stone_used0

# Now and then (with a Builder or a Hauler in the run): a boulder is quarried (the scripted player, hammer in hand, three charges) and a Forge blueprint with large stones and branches
# lies beside the building site for the Builder; stones lying about go to the Storage's yard for the Hauler.
func _bb_stone_supply() -> void:
	if not (_play_roles.has(&"builder") or _play_roles.has(&"hauler")):
		return
	var tree: SceneTree = get_tree()
	var Items = load("res://scripts/items.gd")
	var here: Vector2 = _supply_here()
	var open_forge_bp: bool = false
	for b in tree.get_nodes_in_group("buildings"):
		if b.building_type != null and b.building_type.type_name == "Forge" and b.state != b.State.BUILT:
			open_forge_bp = true
	if _play_roles.has(&"builder") and not open_forge_bp and tree.get_nodes_in_group("forges").size() < 2 and _stone_events < 3:
		_stone_events += 1
		var bp = load("res://scenes/Building.tscn").instantiate()
		bp.building_type = load("res://assets/forge_type.tres")
		bp.position = _free(here + Vector2(rng.randf_range(-60.0, 60.0), rng.randf_range(50.0, 110.0)), Vector2(60, 50))
		world.add_child(bp)
		for i in 4:
			LargeStone.spawn(world, bp.position + Vector2(-50 + i * 22, 36))
			_stones_added += 1
		for i in 2:
			Items.spawn(&"branch", world, bp.position + Vector2(-30 + i * 16, 52))
	# the Hauler: a couple of stones lie about for the Storage's yard
	if _play_roles.has(&"hauler") and kit.has("storage") and is_instance_valid(kit["storage"]) and _count_stones() < 2 and _stone_events < 3:
		_stone_events += 1
		for i in 2:
			LargeStone.spawn(world, _free(here + Vector2(rng.randf_range(-100.0, 100.0), rng.randf_range(60.0, 120.0)), Vector2(30, 30)))
			_stones_added += 1
	# a quarry: one boulder with a short charge, quarried by the scripted player with a pickaxe he is lent for it
	if _stone_events == 2 and not kit.has("quarried"):
		kit["quarried"] = true
		var boulder = load("res://scenes/Boulder.tscn").instantiate()
		boulder.quarry_time = 2.0
		boulder.position = _free(here + Vector2(80.0, 90.0), Vector2(60, 50))
		world.add_child(boulder)
		boulder.quarried.connect(func(_b, _left) -> void: _stones_quarried += 1)
		await get_tree().process_frame
		var held_before: StringName = player.held_tool
		if held_before == &"":
			# (the pickaxe is lent - made out of nothing for the quarrying, so the tool counts are looked away from meanwhile)
			var tool_guard = get_tree().get_first_node_in_group("held_item_guard")
			if tool_guard != null:
				tool_guard.count_check = false
			player.debug_hold(&"pickaxe")
			_item_base[&"pickaxe"] = int(_item_base.get(&"pickaxe", 0)) + 1
			player.global_position = boulder.interact_point()
			var frames: int = 0
			while is_instance_valid(boulder) and not boulder.is_queued_for_deletion() and frames < 900:
				boulder.press_quarry(player)
				await get_tree().process_frame
				frames += 1
			player.hands.clear()
			_item_base[&"pickaxe"] = int(_item_base.get(&"pickaxe", 0)) - 1
			if tool_guard != null:
				tool_guard.count_check = true
				tool_guard.rebase()
	# the Quarryman task: a second boulder is marked for the friend (the Quarry designation), who fetches the pickaxe from the toolbox, quarries, puts it back and hauls the stone
	if _stone_events >= 3 and not kit.has("quarry_task") and friend != null:
		kit["quarry_task"] = true
		var boulder2 = load("res://scenes/Boulder.tscn").instantiate()
		boulder2.quarry_time = 2.0
		boulder2.charges = 2
		boulder2.position = _free(here + Vector2(-90.0, 90.0), Vector2(60, 50))
		world.add_child(boulder2)
		await get_tree().process_frame
		var qtask: Dictionary = friend.orders.ensure_task(&"quarry")
		qtask["boulders"].append(boulder2)

# A finished tool is in the toolbox, in the hands of whoever made it, or beside the forge: never nowhere.
func _check_finished_tool(f: Node2D, kind: StringName) -> void:
	var where: String = f.last_made_where
	var found: bool = false
	match where:
		"toolbox":
			for tb in get_tree().get_nodes_in_group("toolboxes"):
				if tb.count_of(kind) > 0:
					found = true
		"hands":
			found = player.hands.kind == kind or colony.colonists.any(func(c) -> bool: return is_instance_valid(c) and c.order_ai.hands.kind == kind)
		"beside":
			found = true
	if where == "" or not found:
		flag("items", "tool not found:" + String(kind), "a finished %s (the forge says: '%s', message '%s') is not to be found there" % [kind, where, f.last_message])

func _check_ground() -> void:
	_check_loose_tools()
	_check_names()
	_check_blueprint_types()
	# large stones: none lost, none made out of nothing
	var stones: int = _count_stones()
	var expected: int = _stone_base + (LargeStone.made_total - _stone_made0) - _stones_used()
	if stones != expected:
		flag("items", "stones:%d>%d" % [expected, stones], "the large stones in the world are %d, but the start (%d) + all made since (%d: the bug-bash's %d, the quarry's %d, refunds) - those used in blueprints (%d) is %d" % [stones, _stone_base, LargeStone.made_total - _stone_made0, _stones_added, _stones_quarried, _stones_used(), expected])
		_stone_base += stones - expected
	# a Forge a Builder finished is looked after like the bug-bash's own
	for f in get_tree().get_nodes_in_group("forges"):
		_bb_connect(f)
	# the gangplank: nobody on it while it is pulled in
	var sm = colony.ship
	if sm != null and sm.gangplank != null:
		var gp = sm.gangplank
		if not gp.walkable and gp.visible == false and gp.occupied():
			flag("stuck", "on the pulled-in gangplank", "somebody (%s) stands where the gangplank was pulled in, in the water" % str(gp.occupants().map(func(n) -> String: return String(n.name))))
		# the ship's picture never over the boardwalk (arriving, docked or leaving)
		var sh: Node2D = get_tree().get_first_node_in_group("ship")
		if sh != null and sh.visible:
			var over: float = clock._c28_overlap(sh)
			if over > 1.0:
				flag("ui", "ship over boardwalk", "the ship's picture covers %.0f px2 of the boardwalk (state %d)" % [over, int(sm.state)])
	# the hover text matches the place: inside a building nothing outdoors, outdoors the ocean is the sea
	var HoverNames = load("res://scripts/hover_names.gd")
	var rooms = load("res://scripts/building_interior.gd")
	var inside_at: Vector2 = Vector2(2600.0, 100.0)
	var was_inside = player.inside_building
	# (once in a while the player is "inside" a building for the check: the hover and the pointing are asked as if he were)
	var fake_house = kit.get("house")
	if was_inside == null and fake_house != null and is_instance_valid(fake_house):
		player.inside_building = fake_house
		var t_in: String = HoverNames.hovered(get_tree(), inside_at, player).get("text", "")
		var water_in = player.interaction._water_cell()
		player.inside_building = null
		var t_out: String = HoverNames.hovered(get_tree(), inside_at, player).get("text", "")
		if t_in.contains("water") or water_in != null or t_out.contains("water"):
			flag("ui", "hover inside", "inside a building the pointing asks the outdoor map: inside says '%s' (water cell %s), outside at the same coordinates '%s'" % [t_in, str(water_in), t_out])
	elif was_inside != null:
		var here_text: String = HoverNames.hovered(get_tree(), player.global_position, player).get("text", "")
		if here_text.contains("water") or player.interaction._water_cell() != null:
			flag("ui", "hover inside", "the player is inside a building and the hover says '%s'" % here_text)
	if was_inside == null:
		var sea_text: String = HoverNames.hovered(get_tree(), Vector2(-100.0, -100.0), player).get("text", "")
		if sea_text != "" and sea_text != "Sea water":
			pass
		elif sea_text == "":
			flag("ui", "hover outside", "outdoors the ocean at (-100, -100) has no hover text (expected 'Sea water')")

var _stone_events: int = 0

# Where people can be put down at the ship's landing when it is not docked: the end of the boardwalk (the gangplank is pulled in; its cells are open water then).
func _ashore_spot() -> Vector2:
	var sm = colony.ship
	if sm.gangplank != null and sm.gangplank.walkable:
		return sm.board_point()
	# (a landing the player chose has no boardwalk: people are put down on the beach at the landing)
	if WaterMap.dock_plan.is_empty():
		return sm.land_point()
	return Vector2(sm.board_point().x, float(WaterMap.dock_plan["tip_edge"]) - float(WaterMap.dock_plan["dir"]) * 8.0)

# --- Names against ids, blueprint types against what they list ---------------------------------------------------------------------------------

var _name_slot: Control = null

func _words(text: String) -> Array:
	var out: Array = []
	var word: String = ""
	for ch in text.to_lower():
		if ch >= "a" and ch <= "z":
			word += ch
		else:
			if word != "":
				out.append(word)
			word = ""
	if word != "":
		out.append(word)
	return out

var _slot_bad_prev: String = ""

func _check_names() -> void:
	var HoverNames = load("res://scripts/hover_names.gd")
	var Items = load("res://scripts/items.gd")
	# what the player holds: the hover line and the slot
	var dragged: StringName = player.dragger.heavy_kind() if player.dragger.is_dragging() else &""
	var expect: String = ""
	if dragged != &"":
		expect = HeavyItem.name_of(dragged)
	elif player.carrying_planks > 0:
		expect = "Plank"
	elif player.hands.kind != &"" and Items.is_item(player.hands.kind):
		expect = Items.name_of(player.hands.kind)
	elif player.hands.kind in [&"hammer", &"shovel", &"axe"]:
		expect = String(player.hands.kind).capitalize()
	if expect != "":
		var held_text: String = HoverNames.held_name(player, get_tree())
		if not held_text.begins_with(expect):
			flag("ui", "name:held:%s" % str(player.held_item()), "the player holds '%s' (id %s) but the hover line says '%s'" % [expect, str(player.held_item()), held_text])
		if _name_slot == null or not is_instance_valid(_name_slot):
			_name_slot = clock._c29_slot()
		var slot_bad: bool = _name_slot != null and _name_slot.visible and _name_slot._held != "?" and not _name_slot._name_label.text.begins_with(expect) and not (expect == "Plank" and _name_slot._name_label.text.begins_with("Plank"))
		if slot_bad and _slot_bad_prev == str(player.held_item()):
			flag("ui", "name:slot:%s" % str(player.held_item()), "the player holds '%s' (id %s) but the slot says '%s'" % [expect, str(player.held_item()), _name_slot._name_label.text])
		_slot_bad_prev = str(player.held_item()) if slot_bad else ""
	# things lying about
	for s in get_tree().get_nodes_in_group("large_stones"):
		if not s.is_queued_for_deletion() and HoverNames.name_of(s, get_tree()) != "Large stone":
			flag("ui", "name:stone", "a large stone is called '%s'" % HoverNames.name_of(s, get_tree()))
	for it in get_tree().get_nodes_in_group("ground_items"):
		if it.is_queued_for_deletion() or it.kind == &"dough_board" or not Items.is_item(it.kind):
			continue
		var nm: String = HoverNames.name_of(it, get_tree())
		if not nm.begins_with(Items.name_of(it.kind)):
			flag("ui", "name:item:%s" % str(it.kind), "a %s (id %s) lying about is called '%s'" % [Items.name_of(it.kind), str(it.kind), nm])
	# the Orders text of whoever drags a heavy thing
	for c in colony.colonists:
		if not is_instance_valid(c) or c.order_ai == null or not c.order_ai.dragger.is_dragging():
			continue
		var kind: StringName = c.order_ai.dragger.heavy_kind()
		var words: Array = _words(str(c.order_ai.status))
		if kind == &"large_stone" and (words.has("log") or words.has("logs")):
			flag("ui", "name:orders:stone", "%s drags a large stone but the Orders text says '%s'" % [c.display_name, str(c.order_ai.status)])
		if kind == &"log" and words.has("stone"):
			flag("ui", "name:orders:log", "%s drags a log but the Orders text says '%s'" % [c.display_name, str(c.order_ai.status)])

func _check_blueprint_types() -> void:
	var Items = load("res://scripts/items.gd")
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.state == b.State.BUILT or b.building_type == null:
			continue
		for k in b.materials_ready:
			if not b.materials_cost.has(k) and int(b.materials_ready[k]) > 0:
				flag("items", "blueprint type:%s" % str(k), "the blueprint %s holds %s of '%s', which it does not list (%s)" % [b.display_name(), str(b.materials_ready[k]), str(k), str(b.materials_cost)])
		for k in b.materials_cost:
			var kind: StringName = StringName(k)
			if not (Items.is_item(kind) or kind == &"saw_blade" or kind == &"large_stone"):
				flag("items", "blueprint unknown:%s" % str(k), "the blueprint %s lists '%s', which is no item (nothing can be delivered for it)" % [b.display_name(), str(k)])
			elif int(b.materials_ready.get(k, 0)) > int(b.materials_cost[k]):
				flag("items", "blueprint over:%s" % str(k), "the blueprint %s holds %s of '%s' but lists only %s" % [b.display_name(), str(b.materials_ready[k]), str(k), str(b.materials_cost[k])])

# --- Tools lying on the ground for more than a game day -----------------------------------------------------------------------------------------

var _loose_seen: Dictionary = {}

func _check_loose_tools() -> void:
	var Logistics = load("res://scripts/logistics.gd")
	var now: float = clock.total_seconds()
	var hauler_at_work: bool = false
	for c in colony.colonists:
		if is_instance_valid(c) and c.orders != null and c.orders.roles.has(&"hauler"):
			hauler_at_work = true
	var live: Dictionary = {}
	for group in ["hammers", "shovels", "axes", "ground_items"]:
		for n in get_tree().get_nodes_in_group(group):
			if n.is_queued_for_deletion():
				continue
			var kind: StringName = Logistics.tool_kind_of(n)
			if kind == &"" or live.has(n.get_instance_id()):
				continue
			live[n.get_instance_id()] = true
			if not _loose_seen.has(n.get_instance_id()):
				_loose_seen[n.get_instance_id()] = now
				continue
			var reserved = (n.get_meta(&"tool_reserved_by") if n.has_meta(&"tool_reserved_by") else null)
			if reserved != null and is_instance_valid(reserved):
				_loose_seen[n.get_instance_id()] = now
				continue
			if hauler_at_work and now - float(_loose_seen[n.get_instance_id()]) > clock.day_length and Logistics.toolbox_for(get_tree(), kind, n.global_position) != null:
				flag("items", "tool lying:%s" % str(kind), "a %s has lain on the ground at %s for more than a game day (%.0f s) while a Hauler is at work and a toolbox has room for it" % [str(kind), str(n.global_position.round()), now - float(_loose_seen[n.get_instance_id()])])
	for id in _loose_seen.keys():
		if not live.has(id):
			_loose_seen.erase(id)

# --- Scenario 9: the mine -------------------------------------------------------------------------------------------------------------------------

var _mine: MineInterior = null
var _mine_state: String = ""
var _mine_t: float = 0.0
var _mine_ore_base: int = 0
var _mine_dig_t: float = 0.0
var _mine_torch_t: float = 0.0
var _mine_visits: int = 0
var _mine_cells_dug: int = 0
var _mine_torches: int = 0
var _mine_lent: bool = false
var _mine_sleeps: int = 0
var _mine_torches_moved: int = 0
var _mine_dark_digs: int = 0
var _mine_dark_refused: int = 0
var _mine_torch_takes: int = 0

func _setup_mine(kind: String) -> void:
	_mine = null
	_mine_state = ""
	_mine_lent = false
	_mine_visits = 0
	_mine_cells_dug = 0
	_mine_torches = 0
	_mine_sleeps = 0
	_mine_torches_moved = 0
	_mine_torch_takes = 0
	var e: Node = get_tree().get_first_node_in_group("mine_entrances")
	if e == null:
		return
	_mine = e.get_interior()
	_mine.dig_time = 1.5
	_mine_ore_base = _mine.ore_total() + _count_ore()
	if kind == "mine":
		_mine_state = "out"
		_mine_t = 6.0

func _count_ore() -> int:
	var n: int = 0
	for it in get_tree().get_nodes_in_group("ground_items"):
		if it.kind == &"iron_ore" and not it.is_queued_for_deletion():
			n += 1
	for crate in get_tree().get_nodes_in_group("crates"):
		n += int(crate.count_of(&"iron_ore"))
	for c in colony.colonists:
		if is_instance_valid(c) and c.order_ai != null:
			if c.order_ai.hands.kind == &"iron_ore":
				n += 1
	if player != null and player.held_tool == &"iron_ore":
		n += 1
	return n

func _mine_lend(on: bool) -> void:
	if on and not _mine_lent:
		_mine_lent = true
		player.hands.clear()
		player.debug_hold(&"pickaxe")
		_item_base[&"pickaxe"] = int(_item_base.get(&"pickaxe", 0)) + 1
		# (a lent pickaxe is a new, whole one: the durability check counts that as a mend)
		_mend_events += 1
	elif not on and _mine_lent:
		_mine_lent = false
		if player.held_tool == &"pickaxe":
			player.hands.clear()
		_item_base[&"pickaxe"] = int(_item_base.get(&"pickaxe", 0)) - 1

# One tick of the scripted player in scenario 9: out -> enter -> dig / torch / pick up ore -> leave -> sleep -> out ...
func _script_mine(delta: float) -> void:
	if _mine == null or not is_instance_valid(_mine) or player.dead:
		return
	# (the mouse moves over the game all the time, as in a real window: the hover targeting runs on every candidate; headless has no mouse events)
	var hover = player.get("interaction")
	if hover != null:
		hover._mouse_moved_at = hover._now()
		hover._mouse_screen = Vector2(rng.randf_range(20.0, 460.0), rng.randf_range(20.0, 250.0))
	var e: Node = get_tree().get_first_node_in_group("mine_entrances")
	match _mine_state:
		"out":
			_mine_t -= delta
			if _mine_t <= 0.0 and player.state == player.State.FREE and not player.transitioning and not _sleep_fade_running():
				_mine_lend(true)
				player.position = e.door_position()
				player.request_enter(e)
				_mine_state = "entering"
				_mine_t = 10.0
		"entering":
			_mine_t -= delta
			if player.inside_building == e and not player.transitioning:
				_mine_state = "down"
				_mine_t = rng.randf_range(35.0, 60.0)
				_mine_visits += 1
				# (a third of the visits start with a pickaxe that is already part worn: it reaches the 15 % warning and 0 during the visit)
				if rng.randf() < 0.35 and player.held_tool == &"pickaxe":
					player.hands.durability = [24, 10, 4][rng.randi() % 3]
					_mine_worn_t = -1.0
			elif _mine_t <= 0.0:
				flag("stuck", "mine entering", "the scripted player could not go down the mine entrance in 10 s (inside %s, transitioning %s)" % [str(player.inside_building), player.transitioning])
				_mine_state = "out"
				_mine_t = 10.0
		"down":
			# (the friend's stance changes now and then: Follow and Assist go after the player, who is underground)
			if rng.randf() < 0.01:
				friend.set_stance(rng.randi() % 4)
			_mine_t -= delta
			_mine_dig_t -= delta
			_mine_torch_t -= delta
			if player.state != player.State.FREE:
				return
			if _mine_dig_t <= 0.0:
				_mine_dig_t = 0.25
				_mine_dig_step()
			if _mine_torch_t <= 0.0:
				_mine_torch_t = rng.randf_range(15.0, 30.0)
				var pick: float = rng.randf()
				if pick < 0.4:
					_mine_place_torch_item()
				elif pick < 0.7:
					_mine_build_torch()
				else:
					_mine_take_torch_off()
			if _mine_t <= 0.0:
				_mine_state = "leaving"
				_mine_t = 25.0
		"leaving":
			_mine_t -= delta
			if player.inside_building != null and not player.transitioning:
				# (he walks back to the entrance along the floor, a cell at a time, whatever the light: every cell of the way must be one he has seen)
				var way: Array[Vector2] = _mine.path_world(player.global_position, _mine.door_world())
				if way.size() >= 2 and player.global_position.distance_to(_mine.door_world()) > 20.0 and _mine_t > 2.0:
					var step_to: Vector2 = way[1]
					player.global_position = player.global_position.move_toward(step_to, 220.0 * delta)
					_mine._last_ok = player.global_position
					return
				player.position = _mine.exit_point_world()
				player._inside_grace = 0.0
			elif player.inside_building == null and not player.transitioning:
				# (what he carries stays with him: ore is put down outside)
				if player.held_tool == &"iron_ore":
					player.drop_held()
				_mine_lend(false)
				_mine_state = "sleep"
				_mine_t = 3.0
			elif _mine_t <= 0.0:
				flag("stuck", "mine leaving", "the scripted player could not come up out of the mine in 10 s")
				_mine_state = "out"
		"sleep":
			_mine_t -= delta
			if _mine_t <= 0.0 and player.state == player.State.FREE and player.inside_building == null:
				_bb_set_time(clock.day, 0.76)
				_beside_friend(Vector2(25, 10))
				player.rest.value = 15.0
				player._begin_sleep(clock.sleep_rate_outdoors(), "bugbash: the player sleeps")
				_sleeps_started += 1
				_mine_sleeps += 1
				_mine_state = "slept"
		"slept":
			if player.state != player.State.SLEEPING and not _sleep_fade_running():
				_mine_state = "out"
				_mine_t = rng.randf_range(4.0, 10.0)

# Digging in a random direction: from a floor cell near him, towards a rock cell; the press is repeated every tick (E held); worn pickaxes are mended (counted as the scripted player's mends).
func _mine_dig_step() -> void:
	_mine_dig_step_inner()

# The dig goes on only at a rock cell he can SEE (the mine is dark): when the cell he is about to dig is not seen, a torch is set beside it first (a new one, or a placed one moved).
func _mine_light_for(from_cell: Vector2i, target: Vector2i) -> void:
	if _mine.is_seen(target):
		return
	# (two digs in five are made in the dark: digging never depends on light)
	if rng.randf() < 0.4:
		_mine_dark_digs += 1
		return
	var torches_here: Array = []
	for t in get_tree().get_nodes_in_group("torches"):
		if is_instance_valid(t) and not t.is_queued_for_deletion() and _mine.rect_world().has_point(t.global_position):
			torches_here.append(t)
	if player.held_tool == &"iron_ore":
		return
	_mine_lend(false)
	player.hands.clear()
	if torches_here.size() >= 6:
		# (a torch moved: the farthest one comes off its place)
		var far_t: Node2D = torches_here[0]
		for t in torches_here:
			if t.global_position.distance_to(player.global_position) > far_t.global_position.distance_to(player.global_position):
				far_t = t
		var saved_pos: Vector2 = player.global_position
		player.global_position = far_t.global_position + Vector2(0.0, 4.0)
		_mine.take_torch(player, far_t)
		player.global_position = saved_pos
		if player.held_tool == &"torch":
			_mine_torches_moved += 1
	else:
		player.debug_hold(&"torch")
	if player.held_tool == &"torch":
		var msg: String = _mine.place_torch(player, from_cell)
		if msg == "":
			_mine_torches += 1
		elif not msg.begins_with("There is a torch") and not msg.begins_with("Put it on"):
			flag("jobs", "torch refused", "setting a torch at %s beside the rock to dig was refused: '%s'" % [str(from_cell), msg])
			player.hands.clear()
	player.hands.clear()
	_mine_lend(true)
	_mine._update_lights()

func _mine_dig_step_inner() -> void:
	if player.held_tool == &"iron_ore":
		pass
	elif player.held_tool != &"pickaxe":
		_mine_lend(false)
		_mine_lend(true)
	if not _mine.job.is_empty():
		_mine.press_dig(player, _mine.job["cell"])
		return
	# ore lying nearby: pick it up (one held thing: the pickaxe is put down for it, as in the game) now and then
	for it in get_tree().get_nodes_in_group("ground_items"):
		if it.kind == &"iron_ore" and not it.is_queued_for_deletion() and _mine.rect_world().has_point(it.global_position) and rng.randf() < 0.5:
			player.position = _mine.clamp_walk(it.global_position + Vector2(0.0, 2.0))
			if player.held_tool == &"pickaxe":
				_mine_lent = false
				_item_base[&"pickaxe"] = int(_item_base.get(&"pickaxe", 0)) - 1
				player.hands.clear()
			player.take_item(it)
			_mine_state = "down"
			if player.held_tool == &"iron_ore":
				# back to the pickaxe: the ore is put down (a real player would set it down too)
				player.drop_held()
			_mine_lend(true)
			return
	var fl: Array = _mine.floor_cells()
	var near: Array = []
	var here: Vector2i = _mine.cell_of(player.global_position)
	for f in fl:
		if absi(f.x - here.x) + absi(f.y - here.y) <= 4:
			near.append(f)
	if near.is_empty():
		near = fl
	# (most of the time he tunnels towards the nearest ore, so ore is really dug out: the floor cell closest to it is where he digs from)
	if rng.randf() < 0.7:
		var ore_cell := Vector2i(-1, -1)
		var best_d: int = 99999
		for y in _mine.rows:
			for x in _mine.cols:
				if _mine.kind_at(Vector2i(x, y)) == MineGen.ORE:
					var dd: int = absi(x - here.x) + absi(y - here.y)
					if dd < best_d:
						best_d = dd
						ore_cell = Vector2i(x, y)
		if ore_cell.x >= 0:
			var closest: Vector2i = fl[0]
			var cd: int = 99999
			for f in fl:
				var d2: int = absi(f.x - ore_cell.x) + absi(f.y - ore_cell.y)
				if d2 < cd:
					cd = d2
					closest = f
			near = [closest]
			var toward: Array = []
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if _mine.is_diggable_kind(closest + d) and absi((closest + d).x - ore_cell.x) + absi((closest + d).y - ore_cell.y) < cd:
					toward.append(d)
			if not toward.is_empty():
				var tgt: Vector2i = toward[rng.randi() % toward.size()]
				player.global_position = _mine.cell_centre(closest)
				_mine._last_ok = player.global_position
				_mine.facing = tgt
				_mine_mend_gate()
				_mine_light_for(closest, closest + tgt)
				_mine_press_checked(closest + tgt)
				return
	var f: Vector2i = near[rng.randi() % near.size()]
	var dirs: Array = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	dirs.shuffle()
	for d in dirs:
		if _mine.is_diggable_kind(f + d):
			player.global_position = _mine.cell_centre(f)
			_mine._last_ok = player.global_position
			_mine.facing = d
			_mine_mend_gate()
			_mine_light_for(f, f + d)
			_mine_press_checked(f + d)
			var msg: String = _mine.press_dig(player, f + d)
			if msg != "" and msg != " " and not msg.begins_with("The pickaxe is worn out"):
				flag("jobs", "mine dig refused", "the scripted player with the pickaxe in hand was refused a dig: '%s'" % msg)
			_mine_cells_dug = _mine.dug_total
			return

# A pickaxe that is worn out is not mended at once: the scripted player keeps pressing for a few seconds (the refusals and their messages are exercised), then goes to the Forge
# (counted as his mend: a new durability). One that is only wearing out (the repair line) keeps digging.
var _mine_worn_t: float = -1.0

func _mine_mend_gate() -> void:
	if not ToolWear.is_worn_out(&"pickaxe", player.hands.durability):
		_mine_worn_t = -1.0
		return
	if _mine_worn_t < 0.0:
		_mine_worn_t = rng.randf_range(4.0, 9.0)
	_mine_worn_t -= 0.25
	if _mine_worn_t <= 0.0:
		player.hands.durability = -1
		_mend_events += 1
		_mine_worn_t = -1.0

# A torch item from the toolbox, set where he stands (E on the floor) or on a wall beside the floor: instant (the room's own rules: one to a cell, a wall must be seen).
func _mine_place_torch_item() -> void:
	if player.held_tool == &"iron_ore":
		return
	var held_before: StringName = player.held_tool
	_mine_lend(false)
	player.hands.clear()
	player.debug_hold(&"torch")
	var here: Vector2i = _mine.cell_of(player.global_position - Vector2(0.0, 0.5))
	var c: Vector2i = _mine.torch_target(player, null)
	if c != MineInterior.NO_CELL:
		var msg: String = _mine.place_torch(player, c)
		if msg == "":
			_mine_torches += 1
		elif not msg.begins_with("There is a torch") and not msg.begins_with("Put it on"):
			flag("jobs", "torch refused", "placing a torch item at %s was refused: '%s'" % [str(c), msg])
	player.hands.clear()
	_mine_lend(true)

# E on a placed torch with empty hands takes it off; with the pickaxe in the hands it does not (Hands full); the torch taken is set down again where he stands or kept in the hands a moment (the
# torch in the hands lights 3 cells and nothing else is in them).
func _mine_take_torch_off() -> void:
	if player.held_tool == &"iron_ore":
		return
	var torches_here: Array = []
	for t in get_tree().get_nodes_in_group("torches"):
		if is_instance_valid(t) and not t.is_queued_for_deletion() and _mine.rect_world().has_point(t.global_position):
			torches_here.append(t)
	if torches_here.is_empty():
		return
	var t: Node2D = torches_here[rng.randi() % torches_here.size()]
	var keep_pos: Vector2 = player.global_position
	_mine_lend(false)
	player.hands.clear()
	# with the pickaxe in the hands: refused, nothing changes (checked once in a while)
	if rng.randf() < 0.3:
		player.debug_hold(&"pickaxe")
		var refused: String = _mine.take_torch(player, t)
		if refused != "Hands full" or not is_instance_valid(t) or t.is_queued_for_deletion():
			flag("jobs", "torch taken with full hands", "E on a torch with the pickaxe in the hands said '%s' and the torch %s" % [refused, "went" if (not is_instance_valid(t) or t.is_queued_for_deletion()) else "stayed"])
		player.hands.clear()
	player.global_position = t.global_position + Vector2(0.0, 4.0)
	var msg: String = _mine.take_torch(player, t)
	player.global_position = keep_pos
	if msg != "" or player.held_tool != &"torch":
		flag("jobs", "torch not taken", "E on a placed torch with empty hands said '%s' and the hands hold '%s'" % [msg, str(player.held_tool)])
	else:
		_mine_torch_takes += 1
		_mine._update_lights()
		# held: the light round him is the 3-cell one; then it is set down here
		var held_level: float = float(_mine.lit.get(_mine.cell_of(player.global_position - Vector2(0.0, 0.5)), 0.0))
		if held_level <= 0.0 and _mine.daylight_now() <= 0.0:
			flag("ui", "held torch gives no light", "a torch in the hands lit nothing at the player's own cell %s" % str(_mine.cell_of(player.global_position)))
		var c: Vector2i = _mine.torch_target(player, null)
		if c != MineInterior.NO_CELL:
			var put: String = _mine.place_torch(player, c)
			if put == "":
				_mine_torches_moved += 1
			elif not put.begins_with("There is a torch") and not put.begins_with("Put it on"):
				flag("jobs", "torch refused", "setting a taken torch down at %s was refused: '%s'" % [str(c), put])
		player.hands.clear()
	_mine_lend(true)

func _mine_build_torch() -> void:
	var type: BuildingType = load("res://assets/torch_type.tres")
	var fl: Array = _mine.floor_cells()
	var f: Vector2i = fl[rng.randi() % fl.size()]
	var origin: Vector2 = _mine.snap_origin(_mine.cell_centre(f))
	var bm: Node = get_tree().get_first_node_in_group("build_mode")
	var check: Dictionary = bm.check_indoor(type, origin, false) if bm != null and player.inside_building != null else _mine.check_torch(type, origin)
	if not check["ok"]:
		return
	var bp = load("res://scenes/Building.tscn").instantiate()
	bp.building_type = type
	bp.position = origin
	world.add_child(bp)
	bp.add_material(&"branch")
	bp.add_material(&"flat_stone")
	_mine_torches += 1

# Every second (in every scenario): the checks of the mine.
func _check_mine() -> void:
	if _mine == null or not is_instance_valid(_mine) or player == null:
		return
	var Hover = load("res://scripts/hover_names.gd")
	if player.inside_building is MineEntrance:
		# the player in rock
		if not _mine._foot_ok(player.position):
			flag("stuck", "player in rock", "the player's feet are at %s, cell %s, which is %s, not floor" % [str(player.position.round()), str(_mine.cell_of(player.position)), str(_mine.kind_at(_mine.cell_of(player.position)))])
		# no sleeping underground
		if player.state == player.State.SLEEPING:
			flag("jobs", "slept underground", "the player is asleep underground")
		# the camera: inside the mine's rectangle (grown by half a screen) and the limits lifted
		var cam: Camera2D = world.get_node_or_null("Camera2D")
		if cam != null and not player.transitioning:
			var view: Vector2 = cam.get_viewport_rect().size / cam.zoom
			if not _mine.rect_world().grow(view.x * 0.5).has_point(cam.get_screen_center_position()):
				flag("ui", "camera not on the mine", "the camera looks at %s while the player is at %s underground" % [str(cam.get_screen_center_position().round()), str(player.global_position.round())])
		# a hover text from the outdoor world: points of things lying or standing outside
		var outs: int = 0
		for it in get_tree().get_nodes_in_group("ground_items"):
			if outs >= 6:
				break
			if it.global_position.x < 1500.0 and not it.is_queued_for_deletion():
				outs += 1
				var t: String = Hover.hovered(get_tree(), it.global_position + Vector2(0.0, -4.0), player).get("text", "")
				if t != "":
					flag("ui", "outdoor hover underground", "the hover says '%s' at the outdoor point %s while the player is underground" % [t, str(it.global_position.round())])
		var sea: String = Hover.hovered(get_tree(), Vector2(-100.0, -100.0), player).get("text", "")
		if sea != "":
			flag("ui", "sea hover underground", "the hover says '%s' at a point of the ocean while the player is underground" % sea)
		var here_text: String = Hover.hovered(get_tree(), player.global_position + Vector2(rng.randf_range(-60.0, 60.0), rng.randf_range(-40.0, 40.0)), player).get("text", "")
		if here_text.to_lower().contains("water") or here_text.to_lower().contains("tree"):
			flag("ui", "outdoor hover underground", "the hover says '%s' underground" % here_text)
	# the floor is one piece, reachable from the corridor
	if int(clock.total_seconds()) % 5 == 0:
		var floors: int = _mine.floor_cells().size()
		var reach: int = _mine.reachable_floor().size()
		if floors != reach:
			flag("stuck", "mine floor disconnected", "the mine has %d floor cells but only %d can be reached from the corridor" % [floors, reach])
	# ore: the items in the world are exactly the ore dug out of the cells
	var expected: int = _mine_ore_base - _mine.ore_total() - (ForgeScriptRef.ore_used_total - int(_smelt0.get("ore_used", 0)))
	var have: int = _count_ore()
	if have != expected:
		flag("items", "ore:%d>%d" % [expected, have], "iron ore in the world is %d but %d was dug out of the cells (ore base %d, left in the rock %d)" % [have, expected, _mine_ore_base, _mine.ore_total()])
		_mine_ore_base += have - expected

# --- Progress that is lost without a word -----------------------------------------------------------------------------------------------------------
# Every frame: a dig in the mine, or a boulder charge by the player, that ends without being finished must keep its progress (the room's `partial`, the boulder's `kept_left`)
# or say why on the HUD within a second. Anything else is the bug a worn pickaxe used to cause (the bar vanished, nothing was said).
var _pr_cell: Vector2i = Vector2i(-9999, -9999)
var _pr_left: float = -1.0
var _pr_boulders: Dictionary = {}

func _pr_said_recently() -> bool:
	var hud: Node = get_tree().get_first_node_in_group("hud")
	return hud != null and hud._label.visible and float(hud._clock) - float(hud._last_shown_at) < 1.0

func _check_progress_resets() -> void:
	if _mine != null and is_instance_valid(_mine):
		if not _mine.job.is_empty():
			_pr_cell = _mine.job["cell"]
			_pr_left = float(_mine.job["left"])
		elif _pr_left >= 0.0:
			var finished: bool = _mine.kind_at(_pr_cell) == MineGen.FLOOR
			var kept: bool = _mine.partial.has(_pr_cell)
			if not finished and not kept and _pr_left < _mine.dig_time - 0.05 and not _pr_said_recently():
				flag("ui", "mine dig reset silently", "the dig of cell %s ended with %.1f s of %.1f s done, the cell is not dug, its progress was not kept and nothing was said (pickaxe %d of %d)" % [str(_pr_cell), _mine.dig_time - _pr_left, _mine.dig_time, ToolWear.norm(&"pickaxe", player.hands.durability), ToolWear.max_of(&"pickaxe")])
			_pr_left = -1.0
	for b in get_tree().get_nodes_in_group("boulders"):
		var id: int = b.get_instance_id()
		var prev: Array = _pr_boulders.get(id, [false, 0.0, 0])
		if not b.job.is_empty():
			_pr_boulders[id] = [true, float(b.job["left"]), b.charges]
		elif prev[0]:
			if b.charges == prev[2] and b.kept_left <= 0.0 and float(prev[1]) < b.quarry_time - 0.05 and not _pr_said_recently():
				flag("ui", "boulder charge reset silently", "the quarrying of a boulder ended with %.1f s of %.1f s done, the charge is not made, its progress was not kept and nothing was said" % [b.quarry_time - float(prev[1]), b.quarry_time])
			_pr_boulders[id] = [false, 0.0, b.charges]

# --- The dark: lost in the mine; frozen by the idle notice -----------------------------------------------------------------------------------------------

var _lost_t: float = 0.0
var _lost_said: bool = false

# Every second, underground: the first step of the way from the player to the entrance (the shortest floor path) must be a cell he has seen. Otherwise nothing shows him the way back.
func _check_lost_in_mine() -> void:
	if _mine == null or not is_instance_valid(_mine) or player == null or not (player.inside_building is MineEntrance) or player.transitioning:
		_lost_t = 0.0
		return
	if _mine.memory_brightness <= 0.0 or _mine.reveal_all:
		_lost_t = 0.0
		return
	var path: Array[Vector2] = _mine.path_world(player.global_position, _mine.door_world())
	var visible_way: bool = true
	if path.size() >= 2:
		visible_way = _mine.is_seen(_mine.cell_of(path[1])) and _mine.is_seen(_mine.cell_of(path[0]))
	elif path.is_empty():
		# (no walkable route at all: standing in a cell the nav does not know, e.g. just teleported: not "lost", the stuck check covers a real trap)
		visible_way = true
	if visible_way:
		_lost_t = 0.0
		_lost_said = false
		return
	_lost_t += 1.0
	if _lost_t >= 3.0 and not _lost_said:
		_lost_said = true
		flag("stuck", "lost in the mine", "the player at cell %s underground has no visible way back: the next cell towards the entrance %s is not seen (memory %.2f, daylight %.2f, %d torches)" % [str(_mine.cell_of(player.global_position)), str(_mine.cell_of(path[1])) if path.size() >= 2 else "-", _mine.memory_brightness, _mine.daylight_now(), get_tree().get_nodes_in_group("torches").size()])

var _frozen_t: Dictionary = {}
var _frozen_busy_t: Dictionary = {}

# Every frame, for every colonist: the idle notice holds him still only while he is idle and free; never more than 15 s in a row, never for more than 1 s with a job or another state.
# Time while the game is stopped (a letter being read) does not count: he cannot let go until it runs again.
func _check_idle_notice(delta: float) -> void:
	for c in colony.colonists:
		if not is_instance_valid(c):
			continue
		var id: int = c.get_instance_id()
		if not c.idle_frozen or c.hover_held():
			_frozen_t.erase(id)
			_frozen_busy_t.erase(id)
			continue
		if get_tree().paused:
			continue
		_frozen_t[id] = float(_frozen_t.get(id, 0.0)) + delta
		var busy: bool = (c.state != c.State.IDLE and not (c.state == c.State.ORDERED and c.waiting_for_work())) or c.work_claim != null or not c.order_ai.hands.is_empty() or c.orders.stance != 0
		# (something given to him from outside his own frame shows for one frame before the notice lets him go: only held AND busy for a second is a fault)
		if busy:
			_frozen_busy_t[id] = float(_frozen_busy_t.get(id, 0.0)) + delta
		else:
			_frozen_busy_t.erase(id)
		if float(_frozen_busy_t.get(id, 0.0)) > 1.0:
			flag("jobs", "frozen while busy", "%s is held still by the idle notice for %.1f s with something to do (state %s, stance %s, work %s)" % [c.display_name, float(_frozen_busy_t[id]), str(c.State.keys()[c.state]), str(c.orders.stance), str(c.work_claim)])
		if float(_frozen_t[id]) > 15.0:
			flag("stuck", "frozen too long", "%s has been held still by the idle notice for %.0f s (the hold is %.0f s)" % [c.display_name, float(_frozen_t[id]), c.idle_hold_time])

# --- The light itself, every second -------------------------------------------------------------------------------------------------------------------------

func _check_light() -> void:
	if _mine == null or not is_instance_valid(_mine) or player == null:
		return
	var underground: bool = player.inside_building is MineEntrance
	if underground and not player.transitioning:
		_mine._update_lights()
		# a lit cell is a remembered cell
		var lost: int = 0
		for c in _mine.lit.keys():
			if float(_mine.lit[c]) > 0.0 and not _mine.seen.has(c):
				lost += 1
		if lost > 0:
			flag("ui", "lit cell not remembered", "%d lit cell(s) of the mine are not in the seen set (they would go black when the light goes)" % lost)
		# the mask rebuild must stay cheap
		if _mine.last_rebuild_ms > 50.0:
			flag("ui", "light rebuild slow", "the last rebuild of the mine's light mask took %.1f ms (limit 50)" % _mine.last_rebuild_ms)
		# the player is drawn above the darkness and tinted
		if player.z_index <= _mine._overlay.z_index:
			flag("ui", "player under the darkness", "the player is underground with z_index %d under the darkness layer (%d): his outline would not be readable" % [player.z_index, _mine._overlay.z_index])
		# nothing glows from the player: no light of his own without a torch in the hands
		if player.held_tool != &"torch":
			var parts: Dictionary = _mine.light_parts_at(player.global_position - Vector2(0.0, 0.5))
			if float(parts["held"]) > 0.0:
				flag("ui", "light from the player", "the player has no torch in the hands but the held-torch light is %.2f at his cell" % float(parts["held"]))
	elif not underground and not player.transitioning:
		# (outdoors again: the darkness tint and the raised layer are gone)
		if player.z_index != 0 or not player.modulate.is_equal_approx(Color(1, 1, 1, 1)):
			if int(clock.total_seconds()) % 3 == 0:
				flag("ui", "player left dark", "the player is outdoors with z_index %d and modulate %s (it should be 0 and white)" % [player.z_index, str(player.modulate)])

# --- A panel that cannot be closed ---------------------------------------------------------------------------------------------------------------------------

var _panel_t: float = 20.0
var _panel_step: int = 0
var _panel_far: Vector2 = Vector2.ZERO
var _panel_tests: int = 0

# Now and then (outdoors, free, no mode) the colonist list is opened, and closed by a click outside it and, the next time, by Esc: if either leaves it open the panel cannot be closed.
func _script_panels(delta: float) -> void:
	if player == null or player.dead or colony == null or colony.colonist_list == null:
		return
	var list: Node = colony.colonist_list
	_panel_t -= delta
	match _panel_step:
		0:
			if _panel_t <= 0.0 and player.state == player.State.FREE and player.inside_building == null and not player.transitioning and not PanelClickOutside.modes_active(get_tree()) and not get_tree().paused and not _sleep_fade_running():
				list.open(friend)
				_panel_step = 1
				_panel_t = 0.4
		1:
			if _panel_t <= 0.0:
				if not list.is_open:
					_panel_step = 0
					_panel_t = 25.0
					return
				var far: Vector2 = Vector2.ZERO
				for r in list.screen_rects():
					far.x = maxf(far.x, Rect2(r).end.x)
					far.y = maxf(far.y, Rect2(r).end.y)
				_panel_far = far + Vector2(50.0, 50.0)
				_panel_tests += 1
				if _panel_tests % 2 == 1:
					var res: String = list.click_outside.handle_press(_panel_far)
					if list.is_open:
						flag("ui", "panel cannot be closed", "a click outside the colonist list at %s left it open (the helper said '%s')" % [str(_panel_far), res])
				else:
					for i in 3:
						if list.is_open:
							Ui.escape_pressed()
					if list.is_open:
						flag("ui", "panel cannot be closed", "Esc three times left the colonist list open")
				if list.is_open:
					list.close()
				_panel_step = 0
				_panel_t = rng.randf_range(20.0, 40.0)

# --- SCENARIO 10: clay and the tier-2 iron chain ------------------------------------------------------------------------------------------------------------

const CHAIN_KINDS: Array = [&"clay", &"charcoal", &"bloom", &"iron_ore", &"iron_ingot"]

class ChainDragger extends RefCounted:
	func is_dragging() -> bool:
		return false

# What the interaction asks of a player who stands there with empty hands (so the check can ask what he would be offered without touching the real one).
class ChainProbe extends RefCounted:
	var held_tool: StringName = &""
	var dragger: ChainDragger = ChainDragger.new()
	func hands_occupied() -> bool:
		return false
	func dragging_log() -> bool:
		return false

var _ch_state: String = ""
var _ch_t0: float = 0.0
var _ch_stat: Dictionary = {}
var _ch_added: Dictionary = {}
var _ch_lent: Dictionary = {}
var _ch_run_seen: Dictionary = {}
var _ch_loaded_since: Dictionary = {}
var _ch_crate = null
var _ch_dep: ClayDeposit = null
var _ch_burn: CharcoalBurn = null
var _ch_bl: Bloomery = null
var _ch_forge = null
var _ch_bp = null
var _ch_want: int = 6
var _ch_got: int = 0
var _ch_clay_prev: int = -1
var _ch_step_t: float = 0.0
var _ch_sleep_at: float = 90.0
var _ch_resume: String = ""
var _ch_after_sleep: String = ""
var _ch_leak_t: float = 4.0
var _ch_ore_used0: int = 0
var _ch_probe: ChainProbe = ChainProbe.new()
var _ch_light: int = 0
var _ch_forging: int = 0
var _ch_off: Dictionary = {}

# Every run starts with the star in the state the scenario wants (locked for every scenario but the unlocked half of scenario 10) and a clean ledger.
func _setup_chain(kind: String, star: bool) -> void:
	_ch_state = ""
	_ch_stat = {"dug": 0, "blueprints": 0, "burns": 0, "smelts": 0, "forged": 0, "relined": 0, "sleeps": 0, "charcoal": 0, "blooms": 0, "ui": 0}
	_ch_added = {}
	_ch_lent = {}
	_ch_run_seen = {}
	_ch_loaded_since = {}
	_ch_dep = null
	_ch_burn = null
	_ch_bl = null
	_ch_forge = null
	_ch_crate = null
	_ch_want = 6
	_ch_got = 0
	_ch_clay_prev = -1
	_ch_leak_t = 4.0
	_ch_light = 0
	_ch_forging = 0
	if star:
		Unlocks.unlock("star_mining", false)
	else:
		Unlocks.lock("star_mining")
	ItemLedger.reset()
	_ch_ore_used0 = ForgeScriptRef.ore_used_total + Bloomery.ore_used_total
	if kind != "chain":
		return
	_ch_crate = (load("res://scenes/Crate.tscn") as PackedScene).instantiate()
	_ch_crate.position = _free(friend.position + Vector2(90.0, 70.0), Vector2(60, 40))
	world.add_child(_ch_crate)
	var f = kit.get("forge")
	_ch_forge = f if f != null and is_instance_valid(f) else _bb_forge(friend.position + Vector2(-90.0, 60.0))
	_ch_sleep_at = 100.0
	_ch_enter("start")

func _ch_enter(state: String) -> void:
	_ch_state = state
	_ch_t0 = clock.total_seconds()
	_ch_step_t = 0.0

func _ch_since() -> float:
	return clock.total_seconds() - _ch_t0

# A tool taken out of the toolbox for the scripted player (the real way: the box loses it, his hands hold it, it is put back worn as it is; with only worn ones in the box they are
# mended first, counted as the scripted player's mends like the others).
func _chain_lend(kind: StringName, on: bool) -> void:
	if box == null or not is_instance_valid(box):
		return
	if on and not bool(_ch_lent.get(kind, false)):
		var idx: int = box.best_index(kind)
		if idx < 0:
			for e in box.contents:
				if e["kind"] == kind:
					e["dur"] = ToolWear.max_of(kind)
					_mend_events += 1
			idx = box.best_index(kind)
		if idx < 0:
			return
		var dur: int = int(box.contents[idx]["dur"])
		var entry: Dictionary = box.contents[idx]
		if int(entry.get("count", 1)) > 1:
			entry["count"] = int(entry["count"]) - 1
		else:
			box.contents.remove_at(idx)
		if box.has_method("_refresh"):
			box._refresh()
		_ch_lent[kind] = true
		player.hands.clear()
		player.debug_hold(kind)
		player.hands.durability = dur
	elif not on and bool(_ch_lent.get(kind, false)):
		_ch_lent[kind] = false
		if player.held_tool == kind:
			box.add_item(kind, 0, player.hands.durability)
			player.hands.clear()

func _chain_deposit() -> ClayDeposit:
	var best: ClayDeposit = null
	for d in get_tree().get_nodes_in_group("clay_deposits"):
		if d.clay_left > 0 and (best == null or d.global_position.distance_to(player.global_position) < best.global_position.distance_to(player.global_position)):
			best = d
	return best

func _chain_works(kind: String) -> FireWorks:
	for w in get_tree().get_nodes_in_group("fire_works"):
		if is_instance_valid(w) and not w.is_queued_for_deletion() and w.works_kind() == kind:
			return w
	return null

# The first of a kind lying about near the player's work: removed from the ground into the hands (the item is kept: ground -> hands).
func _chain_pick_up(kind: StringName) -> bool:
	for it in get_tree().get_nodes_in_group("ground_items"):
		if it.kind == kind and not it.is_queued_for_deletion():
			it.remove_from_group("ground_items")
			it.queue_free()
			player.hands.clear()
			player.hands.pick_up(kind, 1, false)
			return true
	return false

# One item of a kind out of the crate into the hands.
func _chain_from_crate(kind: StringName) -> bool:
	if _ch_crate == null or not is_instance_valid(_ch_crate) or _ch_crate.count_of(kind) <= 0:
		return false
	if _ch_crate.take_item(kind, 1) <= 0:
		return false
	player.hands.clear()
	player.hands.pick_up(kind, 1, false)
	return true

func _chain_to_crate() -> void:
	if player.held_tool != &"" and _ch_crate != null and is_instance_valid(_ch_crate) and _items_lib().is_item(player.held_tool):
		var k: StringName = player.held_tool
		if _ch_crate.add_item(k, 1) > 0:
			player.hands.clear()

func _items_lib():
	return load("res://scripts/items.gd")

func _chain_go(target: Vector2) -> void:
	player.global_position = target + Vector2(0.0, 6.0)

func _ch_flag_if_slow(max_s: float, what: String) -> bool:
	if _ch_since() > max_s:
		flag("jobs", "chain stuck:" + _ch_state, "the scripted player could not finish '%s' in %d game seconds (%s): clay in the crate %d, works %s/%s" % [_ch_state, int(_ch_since()), what, _ch_crate.count_of(&"clay") if _ch_crate != null and is_instance_valid(_ch_crate) else -1, str(_ch_burn), str(_ch_bl)])
		return true
	return false

func _script_chain(delta: float) -> void:
	if _ch_state == "" or player.dead or _ch_crate == null or not is_instance_valid(_ch_crate):
		return
	# (the Hauler moves what lies about: nothing the chain makes is "dropped")
	for it in get_tree().get_nodes_in_group("ground_items"):
		if CHAIN_KINDS.has(it.kind):
			_supplied_ids[it.get_instance_id()] = true
	if player.state == player.State.SLEEPING or _sleep_fade_running() or player.transitioning or get_tree().paused:
		return
	if player.state != player.State.FREE or player.inside_building != null:
		return
	_ch_step_t -= delta
	# a night's sleep now and then (the burn and the smelt run through the sleep skip)
	if _t_run >= _ch_sleep_at and _ch_state in ["burn_wait", "bl_wait", "idle"]:
		_ch_sleep_at = _t_run + 160.0
		_ch_after_sleep = _ch_state
		_chain_lend(&"shovel", false)
		_chain_lend(&"fire_starter", false)
		_bb_set_time(clock.day, 0.76)
		_beside_friend(Vector2(25.0, 10.0))
		player.rest.value = 15.0
		player._begin_sleep(clock.sleep_rate_outdoors(), "bugbash: the player sleeps")
		_sleeps_started += 1
		_ch_stat["sleeps"] = int(_ch_stat["sleeps"]) + 1
		_ch_enter("slept")
		return
	var unlocked: bool = Unlocks.is_unlocked("star_mining")
	match _ch_state:
		"slept":
			_ch_enter(_ch_after_sleep)
		"start":
			if _ch_step_t <= 0.0:
				_ch_want = 6 if unlocked else 3
				_ch_got = 0
				_ch_dep = null
				_ch_enter("dig")
		"dig":
			if _ch_dep == null or not is_instance_valid(_ch_dep) or _ch_dep.is_pit or _ch_dep.clay_left <= 0:
				_ch_dep = _chain_deposit()
				_ch_clay_prev = -1
				if _ch_dep == null:
					# every deposit is a pit: nothing more to dig
					_chain_lend(&"shovel", false)
					_ch_enter("gather")
					return
			_chain_lend(&"shovel", true)
			_chain_go(_ch_dep.interact_point())
			if _ch_clay_prev < 0:
				_ch_clay_prev = _ch_dep.clay_left
			if player.held_tool != &"shovel":
				# (the Hauler has the box's shovel just now: wait for it)
				_ch_flag_if_slow(160.0 + 12.0 * float(_ch_want), "no shovel to be had")
				return
			var msg: String = _ch_dep.press_dig(player)
			if msg.contains("worn out"):
				# (the fast wear: a fresh shovel from the box, counted as a mend)
				_chain_lend(&"shovel", false)
				_chain_lend(&"shovel", true)
			elif msg != "" and msg != " ":
				flag("jobs", "clay refused", "digging clay with the shovel in hand was refused: '%s'" % msg)
			if _ch_dep.clay_left < _ch_clay_prev:
				_ch_got += _ch_clay_prev - _ch_dep.clay_left
				_ch_stat["dug"] = int(_ch_stat["dug"]) + (_ch_clay_prev - _ch_dep.clay_left)
				_ch_clay_prev = _ch_dep.clay_left
			if _ch_got >= _ch_want:
				_chain_lend(&"shovel", false)
				_ch_enter("gather")
			else:
				_ch_flag_if_slow(40.0 + 12.0 * float(_ch_want), "digging clay: %d of %d, deposit %s" % [_ch_got, _ch_want, str(_ch_dep)])
		"gather":
			# the lumps lying beside the deposit go into the crate (a ground item becomes crate contents: the count is kept)
			for it in get_tree().get_nodes_in_group("ground_items"):
				if it.kind == &"clay" and not it.is_queued_for_deletion() and it.global_position.distance_to(_ch_crate.global_position) < 700.0:
					if _ch_crate.add_item(&"clay", 1) > 0:
						it.remove_from_group("ground_items")
						it.queue_free()
			if not unlocked:
				_ch_stat["ui"] = int(_ch_stat["ui"]) + 1
				_ch_enter("ui")
			elif _ch_resume != "":
				var back: String = _ch_resume
				_ch_resume = ""
				_ch_enter(back)
			else:
				_ch_enter("bloomery")
		"ui":
			# locked: the build menu and the Forge panel are opened now and then, and a hidden building is tried (nothing of it may show or be chosen)
			var bm: Node = world.get_node_or_null("BuildMode")
			if bm != null:
				bm._set_active(true)
				_ch_step_t = 0.3
				_ch_enter("ui_menu")
			else:
				_ch_enter("idle")
		"ui_menu":
			if _ch_step_t > 0.0:
				return
			var bm2: Node = world.get_node_or_null("BuildMode")
			if bm2 != null:
				for l in Unlocks.find_leaks([Ui.menu_root, Ui.over_root, Ui.text_root]):
					flag("ui", "locked name in the build menu:" + l["word"], "the hidden word '%s' is in the open build menu: '%s' (%s)" % [l["word"], String(l["text"]).left(80), l["where"]])
				for t in bm2.building_types:
					if bm2.is_hidden(t):
						var before: int = bm2.type_index
						bm2._select_type(bm2.building_types.find(t))
						if bm2.type_index != before:
							flag("ui", "hidden type chosen", "the hidden building %s could be chosen in build mode" % t.type_name)
				bm2._set_active(false)
			if _ch_forge != null and is_instance_valid(_ch_forge):
				_chain_go(_ch_forge.interact_point())
				_ch_forge.open_for(player)
				_ch_step_t = 0.6
				_ch_enter("ui_forge")
			else:
				_ch_enter("idle")
		"ui_forge":
			if _ch_step_t > 0.0:
				return
			if _ch_forge != null and is_instance_valid(_ch_forge):
				for l in Unlocks.find_leaks([Ui.menu_root, Ui.over_root, Ui.text_root]):
					flag("ui", "locked name in the Forge panel:" + l["word"], "the hidden word '%s' is in the open Forge panel: '%s' (%s)" % [l["word"], String(l["text"]).left(80), l["where"]])
				_ch_forge.close()
			_ch_enter("idle")
		"idle":
			if _ch_since() > 14.0:
				_ch_got = 0
				_ch_want = 3
				_ch_dep = null
				_ch_enter("dig")
		"bloomery":
			if _chain_works("bloomery") != null:
				_ch_bl = _chain_works("bloomery") as Bloomery
				_ch_enter("burn_build")
				return
			if _ch_crate.count_of(&"clay") < 6:
				_ch_want = 6 - _ch_crate.count_of(&"clay")
				_ch_got = 0
				_ch_dep = null
				_ch_resume = "bloomery"
				_ch_enter("dig")
				return
			_ch_bp = load("res://scenes/Building.tscn").instantiate()
			_ch_bp.building_type = load("res://assets/bloomery_type.tres")
			_ch_bp.position = _free(friend.position + Vector2(-60.0, 80.0), Vector2(50, 40))
			world.add_child(_ch_bp)
			_ch_enter("bloomery_fill")
		"bloomery_fill":
			if _ch_bp == null or not is_instance_valid(_ch_bp):
				_ch_enter("bloomery")
				return
			_ch_crate.take_item(&"clay", 6)
			for i in 6:
				_ch_bp.add_material(&"clay")
			for i in 6:
				_ch_bp.add_material(&"flat_stone")
			for i in 12:
				if is_instance_valid(_ch_bp) and _ch_bp.state != _ch_bp.State.BUILT:
					_ch_bp.hammer_hit()
			_ch_stat["blueprints"] = int(_ch_stat["blueprints"]) + 1
			_ch_enter("bloomery_wait")
		"bloomery_wait":
			_ch_bl = _chain_works("bloomery") as Bloomery
			if _ch_bl != null:
				_ch_enter("burn_build")
			elif _ch_since() > 3.0:
				flag("jobs", "bloomery not built", "the bloomery blueprint was supplied and hammered but no Bloomery stands")
				_ch_enter("idle")
		"burn_build":
			if _chain_works("charcoal_burn") != null:
				_ch_burn = _chain_works("charcoal_burn") as CharcoalBurn
				_ch_enter("burn_load")
				return
			_ch_bp = load("res://scenes/Building.tscn").instantiate()
			_ch_bp.building_type = load("res://assets/charcoal_burn_type.tres")
			_ch_bp.position = _free(friend.position + Vector2(70.0, 90.0), Vector2(80, 40))
			world.add_child(_ch_bp)
			_ch_enter("burn_fill")
		"burn_fill":
			if _ch_bp == null or not is_instance_valid(_ch_bp):
				_ch_enter("burn_build")
				return
			for i in 4:
				_ch_bp.add_material(&"flat_stone")
			for i in 12:
				if is_instance_valid(_ch_bp) and _ch_bp.state != _ch_bp.State.BUILT:
					_ch_bp.hammer_hit()
			_ch_stat["blueprints"] = int(_ch_stat["blueprints"]) + 1
			_ch_enter("burn_built")
		"burn_built":
			_ch_burn = _chain_works("charcoal_burn") as CharcoalBurn
			if _ch_burn != null:
				_ch_enter("burn_load")
			elif _ch_since() > 3.0:
				flag("jobs", "burn not built", "the charcoal burn blueprint was supplied and hammered but no burn stands")
				_ch_enter("idle")
		"burn_load":
			if _ch_burn == null or not is_instance_valid(_ch_burn):
				_ch_enter("burn_build")
				return
			_chain_go(_ch_burn.interact_point())
			if _ch_burn.output > 0:
				_ch_enter("collect_charcoal")
				return
			if _ch_burn.lit or _ch_burn.run_left > 0.0:
				_ch_enter("burn_wait")
				return
			if _ch_step_t > 0.0:
				return
			_ch_step_t = 0.15
			if _ch_burn.wood < _ch_burn.capacity():
				player.hands.clear()
				player.hands.pick_up(&"branch", 1, false)
				var m: String = _ch_burn.press_load(player)
				if m != "":
					flag("jobs", "burn refused", "loading a branch into the charcoal burn was refused: '%s' (wood %d/%d)" % [m, _ch_burn.wood, _ch_burn.capacity()])
					player.hands.clear()
			else:
				_chain_lend(&"fire_starter", true)
				var l: String = _ch_burn.press_light(player)
				if l != "" and l != " ":
					flag("jobs", "burn will not light", "the fire starter at a full charcoal burn said '%s'" % l)
				if _ch_burn.lit:
					_chain_lend(&"fire_starter", false)
					_ch_stat["burns"] = int(_ch_stat["burns"]) + 1
					_ch_enter("burn_wait")
				else:
					_ch_flag_if_slow(120.0, "lighting the burn: wood %d/%d, sparks %d" % [_ch_burn.wood, _ch_burn.capacity(), _ch_burn.spark_count])
		"burn_wait":
			if _ch_burn == null or not is_instance_valid(_ch_burn):
				_ch_enter("burn_build")
			elif _ch_burn.output > 0:
				_ch_enter("collect_charcoal")
			else:
				_ch_flag_if_slow(_ch_burn.charcoal_burn_time * 2.0 + 60.0, "waiting for the burn: lit %s, %.0f s left" % [_ch_burn.lit, _ch_burn.run_left])
		"collect_charcoal":
			_chain_go(_ch_burn.interact_point())
			if _ch_step_t > 0.0:
				return
			_ch_step_t = 0.1
			if _ch_burn.output > 0:
				# the interaction would offer it to empty hands
				player.hands.clear()
				var offered: bool = "fw_take" in _ch_burn.actions_for(player)
				if not offered:
					flag("items", "cannot collect charcoal", "the charcoal burn holds %d charcoal but the interaction does not offer to take it" % _ch_burn.output)
				var t: String = _ch_burn.take_output(player)
				if t != "":
					flag("items", "charcoal refused", "taking charcoal from the burn said '%s'" % t)
				_chain_to_crate()
				_ch_stat["charcoal"] = int(_ch_stat["charcoal"]) + 1
			else:
				_ch_enter("bl_load")
		"bl_load":
			if _ch_bl == null or not is_instance_valid(_ch_bl):
				_ch_bl = _chain_works("bloomery")
				if _ch_bl == null:
					_ch_enter("bloomery")
				return
			_chain_go(_ch_bl.interact_point())
			if _ch_bl.output > 0:
				_ch_enter("collect_blooms")
				return
			if _ch_bl.lit or _ch_bl.run_left > 0.0 and not _ch_bl.relining:
				_ch_enter("bl_wait")
				return
			if _ch_step_t > 0.0:
				return
			_ch_step_t = 0.15
			if _ch_bl.lining_spent() or _ch_bl.relining:
				# the lining is spent: 3 clay in, one per press, then the relining runs by itself
				if _ch_bl.relining:
					_ch_flag_if_slow(120.0, "relining")
					return
				if _chain_from_crate(&"clay"):
					var rm: String = _ch_bl.press_load(player)
					if rm != "":
						flag("jobs", "reline refused", "carrying clay to the spent bloomery was refused: '%s'" % rm)
						_chain_to_crate()
					elif _ch_bl.relining:
						_ch_stat["relined"] = int(_ch_stat["relined"]) + 1
				else:
					_ch_want = 3
					_ch_got = 0
					_ch_dep = null
					_ch_resume = "bl_load"
					_ch_enter("dig")
				return
			if _ch_bl.ore_in < _ch_bl.ore_per_batch:
				# an ore from the mine's heap (the bug-bash's own, noted): picked up and put in
				var ore: Node2D = _items_lib().spawn(&"iron_ore", world, _ch_bl.global_position + Vector2(rng.randf_range(-30.0, 30.0), 24.0))
				_ch_added[&"iron_ore"] = int(_ch_added.get(&"iron_ore", 0)) + 1
				_supplied_ids[ore.get_instance_id()] = true
				if _chain_pick_up(&"iron_ore"):
					var om: String = _ch_bl.press_load(player)
					if om != "":
						flag("jobs", "ore refused", "loading iron ore into the bloomery was refused: '%s' (ore %d/%d)" % [om, _ch_bl.ore_in, _ch_bl.ore_per_batch])
						_chain_to_crate()
				return
			if _ch_bl.charcoal_in < _ch_bl.charcoal_per_batch:
				if _chain_from_crate(&"charcoal"):
					var cm: String = _ch_bl.press_load(player)
					if cm != "":
						flag("jobs", "charcoal refused", "loading charcoal into the bloomery was refused: '%s'" % cm)
						_chain_to_crate()
				else:
					# no charcoal in the crate: another burn
					_ch_enter("burn_load")
				return
			_chain_lend(&"fire_starter", true)
			var ll: String = _ch_bl.press_light(player)
			if ll != "" and ll != " ":
				flag("jobs", "bloomery will not light", "the fire starter at a loaded bloomery said '%s'" % ll)
			if _ch_bl.lit:
				_chain_lend(&"fire_starter", false)
				_ch_stat["smelts"] = int(_ch_stat["smelts"]) + 1
				_ch_enter("bl_wait")
			else:
				_ch_flag_if_slow(120.0, "lighting the bloomery")
		"bl_wait":
			if _ch_bl == null or not is_instance_valid(_ch_bl):
				_ch_enter("bloomery")
			elif _ch_bl.output > 0:
				_ch_enter("collect_blooms")
			else:
				_ch_flag_if_slow(_ch_bl.smelt_time * 2.0 + 60.0, "waiting for the smelt: lit %s, %.0f s left" % [_ch_bl.lit, _ch_bl.run_left])
		"collect_blooms":
			_chain_go(_ch_bl.interact_point())
			if _ch_step_t > 0.0:
				return
			_ch_step_t = 0.1
			if _ch_bl.output > 0:
				player.hands.clear()
				if not ("fw_take" in _ch_bl.actions_for(player)):
					flag("items", "cannot collect blooms", "the bloomery holds %d blooms but the interaction does not offer to take them" % _ch_bl.output)
				var bt: String = _ch_bl.take_output(player)
				if bt != "":
					flag("items", "bloom refused", "taking a bloom from the bloomery said '%s'" % bt)
				_chain_to_crate()
				_ch_stat["blooms"] = int(_ch_stat["blooms"]) + 1
			else:
				_ch_forging = 0
				_ch_enter("forge")
		"forge":
			# each bloom: in the hands, 1 charcoal lying by the forge (from the crate), the hammer from the toolbox, E held for bloom_forge_time
			if _ch_forge == null or not is_instance_valid(_ch_forge):
				_ch_enter("idle")
				return
			_chain_go(_ch_forge.interact_point())
			if player.held_tool == &"iron_ingot":
				_chain_to_crate()
				_ch_stat["forged"] = int(_ch_stat["forged"]) + 1
				_ch_step_t = 0.2
				return
			if player.held_tool == &"bloom":
				var fm: String = _ch_forge.press_bloom(player)
				if fm == "Needs a hammer" or fm == "Mend the hammer first" or fm == "Someone is using it.":
					# (the toolbox's hammer is out with somebody or worn: the bloom goes back and he tries again later; it is a problem only when it lasts)
					_chain_to_crate()
					_ch_forging += 1
					if _ch_forging > 40:
						flag("jobs", "forge hammer never free", "forging a bloom said '%s' for a long time" % fm)
						_ch_forging = 0
					_ch_step_t = 4.0
				elif fm != "" and fm != " ":
					flag("jobs", "forge bloom refused", "forging a bloom at the Forge said '%s'" % fm)
					_chain_to_crate()
					_ch_enter("idle")
				else:
					_ch_flag_if_slow(90.0, "forging a bloom")
				return
			if _ch_step_t > 0.0:
				return
			_ch_step_t = 0.2
			if _ch_crate.count_of(&"bloom") > 0 and _ch_crate.count_of(&"charcoal") > 0:
				if _ch_crate.take_item(&"charcoal", 1) > 0:
					var lump: Node2D = _items_lib().spawn(&"charcoal", world, _ch_forge.global_position + Vector2(12.0, 30.0))
					_supplied_ids[lump.get_instance_id()] = true
				_chain_from_crate(&"bloom")
				_ch_t0 = clock.total_seconds()
			else:
				# nothing more to forge now (a bloom or the charcoal is missing): back to the clay, the burn, the next batch
				_ch_got = 0
				_ch_want = 3
				_ch_dep = null
				_ch_enter("dig_again")
		"dig_again":
			# the lining counts its smelts: a few clay in the crate for the relining, then the next batch
			if _ch_crate.count_of(&"clay") >= 3:
				_ch_enter("burn_load")
			else:
				_ch_dep = null
				_ch_got = 0
				_ch_want = 3 - _ch_crate.count_of(&"clay")
				_ch_resume = "burn_load"
				_ch_enter("dig")

# Every second: the counts, the works, and what the locked game must never show.
func _check_chain() -> void:
	if player == null or colony == null:
		return
	var tree: SceneTree = get_tree()
	var star: bool = Unlocks.is_unlocked("star_mining")
	# --- a hidden name anywhere the player could read it, or a hidden thing in the world
	if not star:
		_ch_leak_t -= 1.0
		if _ch_leak_t <= 0.0:
			_ch_leak_t = 4.0
			var extra: Array = [{"text": load("res://scripts/hover_names.gd").held_name(player, tree), "where": "the held item's name"}]
			var hud: Node = tree.get_first_node_in_group("hud")
			if hud != null and hud.get("_label") != null:
				extra.append({"text": hud._label.text, "where": "the HUD message"})
			for l in Unlocks.find_leaks([Ui.menu_root, Ui.over_root, Ui.text_root], extra):
				flag("ui", "locked name:%s:%s" % [l["word"], String(l["where"]).get_file()], "the hidden word '%s' is on screen while star_mining is locked: '%s' (%s)" % [l["word"], String(l["text"]).left(80), l["where"]])
			for l in Unlocks.world_leaks(tree):
				flag("items", "locked thing:" + String(l["what"]), "%s exists in the world while star_mining is locked (%s)" % [l["what"], l["where"]])
	if _ch_state == "":
		# (the counts only follow the chain scenario's own run: the others never touch clay, ore or the tier-2 things, but they are locked and must hold none)
		for kind in [&"charcoal", &"bloom"]:
			if not star and ItemLedger.in_world(tree, kind) != 0:
				flag("items", "locked item:" + String(kind), "%d %s in the world while star_mining is locked" % [ItemLedger.in_world(tree, kind), kind])
		return
	for kind in [&"clay", &"charcoal", &"bloom"]:
		var expected: int = ItemLedger.made_of(kind) - ItemLedger.used_of(kind)
		var actual: int = ItemLedger.in_world(tree, kind)
		if actual != expected:
			# (an item in transit - handed from the ground to a hand in the middle of a frame - is only a problem when the count is still off a second later)
			if int(_ch_off.get(kind, -999)) == actual - expected:
				flag("items", "chain count:%s:%d>%d" % [kind, expected, actual], "the %s in the world are %d but %d were made and %d used (%d expected): the count changed without a job explaining it" % [kind, actual, ItemLedger.made_of(kind), ItemLedger.used_of(kind), expected])
				# (rebased, so a later change is told too)
				ItemLedger.made[kind] = int(ItemLedger.made.get(kind, 0)) + (actual - expected)
				_ch_off.erase(kind)
			else:
				_ch_off[kind] = actual - expected
		else:
			_ch_off.erase(kind)
	var ore_expected: int = int(_ch_added.get(&"iron_ore", 0)) - (ForgeScriptRef.ore_used_total + Bloomery.ore_used_total - _ch_ore_used0)
	var ore_actual: int = ItemLedger.in_world(tree, &"iron_ore")
	if ore_actual != ore_expected:
		flag("items", "chain ore:%d>%d" % [ore_expected, ore_actual], "the iron ore in the world is %d but the bug-bash added %d and the smelters used %d (%d expected)" % [ore_actual, int(_ch_added.get(&"iron_ore", 0)), ForgeScriptRef.ore_used_total + Bloomery.ore_used_total - _ch_ore_used0, ore_expected])
		_ch_added[&"iron_ore"] = int(_ch_added.get(&"iron_ore", 0)) + (ore_actual - ore_expected)
	# --- the works
	var now: float = clock.total_seconds()
	for fw in tree.get_nodes_in_group("fire_works"):
		if not is_instance_valid(fw) or fw.is_queued_for_deletion():
			continue
		var id: int = fw.get_instance_id()
		var rec: Dictionary = _ch_run_seen.get(id, {})
		if fw.run_left > 0.0:
			if rec.has("left") and is_equal_approx(float(rec["left"]), fw.run_left) and not tree.paused:
				if now - float(rec["at"]) > 25.0:
					flag("jobs", "works stuck:" + fw.works_kind(), "the %s has a run whose timer stands still at %.1f s (lit %s) for 25 game seconds" % [fw.display_title(), fw.run_left, fw.lit])
			else:
				rec = {"left": fw.run_left, "at": now}
		else:
			rec = {}
		_ch_run_seen[id] = rec
		if fw.lit and fw.run_left <= 0.0:
			flag("jobs", "works lit no time:" + fw.works_kind(), "the %s is lit with no time left (stuck lit)" % fw.display_title())
		if fw.works_kind() == "bloomery" and fw.relining and fw.run_left <= 0.0:
			flag("jobs", "bloomery relining no timer", "the bloomery is relining with no timer running")
		if fw.output > 0 and fw.output_kind == &"":
			flag("items", "works output no kind:" + fw.works_kind(), "the %s holds %d finished items of no kind" % [fw.display_title(), fw.output])
		if fw.output > 0 and star and not ("fw_take" in fw.actions_for(_ch_probe)):
			flag("items", "works cannot collect:" + fw.works_kind(), "the %s holds %d finished items that the interaction would not offer to take" % [fw.display_title(), fw.output])
		# loaded and never lit
		var loaded: bool = false
		if fw.works_kind() == "charcoal_burn":
			loaded = fw.wood > 0
		elif fw.works_kind() == "bloomery":
			loaded = fw.ore_in > 0 or fw.charcoal_in > 0
		if loaded and not fw.lit and fw.run_left <= 0.0 and fw.output <= 0:
			if not _ch_loaded_since.has(id):
				_ch_loaded_since[id] = now
			elif now - float(_ch_loaded_since[id]) > 600.0:
				flag("jobs", "loaded never lit:" + fw.works_kind(), "the %s has been loaded for 10 game minutes and nobody lit it (it cannot be started: %s)" % [fw.display_title(), fw.ready_block()])
				_ch_loaded_since[id] = now
		else:
			_ch_loaded_since.erase(id)

# --- The three fixes: clay orientation, selecting a colonist, digging in the dark -----------------------------------------------------------------------------

# A press of the dig at a rock cell next to him with the pickaxe in the hands: it must start a job on that cell (or finish the one in hand), whatever the light.
func _mine_press_checked(c: Vector2i) -> void:
	if _mine == null or not _mine.is_diggable_kind(c) or player.held_tool != &"pickaxe":
		return
	var was_job: bool = not _mine.job.is_empty() and _mine.job["cell"] == c
	var seen_before: bool = _mine.is_seen(c)
	var msg: String = _mine.press_dig(player, c)
	var started: bool = not _mine.job.is_empty() and _mine.job["cell"] == c
	if not seen_before:
		_mine_dark_refused += 0 if started or msg != "" else 1
	if msg.strip_edges() == "" and not started and not was_job and not (msg == " "):
		flag("jobs", "dig refused: light", "the dig at the rock cell %s next to him (pickaxe in the hands) started nothing and said nothing (seen %s, lit level %.2f): digging must not depend on light" % [str(c), seen_before, float(_mine.lit.get(c, 0.0))])
	elif msg.strip_edges() != "" and msg != "Solid rock" and not msg.contains("worn out") and not msg.contains("wearing") and not msg.contains("pickaxe"):
		flag("jobs", "dig refused: " + msg, "the dig at the rock cell %s was refused with '%s' (seen %s)" % [str(c), msg, seen_before])

var _sel_t: float = 30.0
var _sel_tests: int = 0
var _sel_fail: int = 0
var _hover_gone: Dictionary = {}
var _hover_until: float = -1.0
var _hover_target: Node = null

# Once in a while a real click on a random colonist's body (up to 3 tries at his position at the moment): the colonist list must open on him.
func _check_selection(delta: float) -> void:
	if player == null or colony == null or colony.colonist_list == null or player.dead:
		return
	_sel_t -= delta
	if _sel_t > 0.0:
		return
	_sel_t = rng.randf_range(35.0, 55.0)
	if get_tree().paused or PanelClickOutside.modes_active(get_tree()) or _sleep_fade_running() or player.transitioning:
		return
	var pool: Array = []
	for c in colony.colonists:
		if is_instance_valid(c) and not c.dead and c.visible and not c.in_room and c.talk_block_reason() == "":
			pool.append(c)
	if pool.is_empty():
		return
	var target: Node = pool[rng.randi() % pool.size()]
	var list: Node = colony.colonist_list
	var ok: bool = false
	var tries: int = 0
	for attempt in 3:
		tries += 1
		if not is_instance_valid(target) or target.talk_block_reason() != "":
			ok = true
			break
		# (the first click anywhere on his body, a retry at his head: a player clicks higher when the first click lands on something at his feet)
		var p: Vector2 = ColonistHit.rect_of(target).get_center() + (Vector2(rng.randf_range(-9.0, 9.0), rng.randf_range(-13.0, 13.0)) if attempt == 0 else Vector2(rng.randf_range(-6.0, 6.0), rng.randf_range(-15.0, -11.0)))
		colony.selected = null
		# (the press as the interaction takes it first: the picker's selection; a click that is not for a colonist would go on to pick things up, which the check must not do)
		var picked: Node = get_tree().get_first_node_in_group("colonist_picker").select_at(p, player)
		# (several people standing on one spot: the nearest to the click wins, so any colonist whose box holds the click counts)
		if picked != null and colony.selected == picked and list.is_open and (picked == target or ColonistHit.rect_of(picked).has_point(p)):
			ok = true
			break
	_sel_tests += 1
	if not ok:
		_sel_fail += 1
		flag("ui", "colonist not selectable", "%s could not be selected in %d clicks on his body (state %s, stance %s, at %s; the player at %s)" % [target.display_name, tries, target.State.keys()[target.state], str(target.orders.name_now()), str(target.global_position), str(player.global_position)])
	if list.is_open:
		list.close()
	colony.selected = null
	# and the cursor hover: the cursor goes on a colonist for 2 s (the hover freeze must hold him and let him go 1.5 s after the cursor leaves: _check_clay watches that)
	var picker: Node = get_tree().get_first_node_in_group("colonist_picker")
	if picker != null and is_instance_valid(target) and rng.randf() < 0.5:
		_hover_until = clock.total_seconds() + 2.0
		_hover_target = target

# Every second: every clay deposit has its clay edge toward the land, a straight bank, turned in exact quarter turns only.
func _check_clay() -> void:
	# (the scripted cursor: on the colonist chosen above for 2 s, then far away again)
	var pk: Node = get_tree().get_first_node_in_group("colonist_picker")
	if pk != null:
		if _hover_until > 0.0 and clock.total_seconds() < _hover_until and is_instance_valid(_hover_target):
			pk.override_world = ColonistHit.rect_of(_hover_target).get_center()
		else:
			pk.override_world = Vector2(-9999.0, -9999.0)
			_hover_until = -1.0
	for d in get_tree().get_nodes_in_group("clay_deposits") + get_tree().get_nodes_in_group("clay_pits"):
		if not is_instance_valid(d):
			continue
		var want: Dictionary = ClayDeposit.orientation_for(d.cell)
		if d.turn != int(want["turn"]) or d.sprite.rotation != 0.0 or d.sprite.scale != Vector2.ONE or d.sprite.texture_filter != CanvasItem.TEXTURE_FILTER_NEAREST or d.sprite.flip_h or d.sprite.flip_v:
			flag("ui", "clay orientation:" + str(d.cell), "the clay deposit at %s faces %s (turn %d, sprite rotation %.2f, scale %s) but its land is on %s: it should face %s" % [str(d.cell), ClayDeposit.SIDE_NAMES[d.turn], d.turn, d.sprite.rotation, str(d.sprite.scale), str(want["sides"]), ClayDeposit.SIDE_NAMES[int(want["turn"])]])
		elif d.orientation_kind != "bank":
			flag("ui", "clay not a bank:" + str(d.cell), "the clay deposit at %s is a '%s' cell (land on %s): only straight banks are placed" % [str(d.cell), d.orientation_kind, str(want["sides"])])
	# a colonist frozen by the cursor hover long after the cursor left (the picker's cursor is the real one: nobody is over a colonist in a headless run)
	var now: float = clock.total_seconds()
	for c in colony.colonists:
		if not is_instance_valid(c):
			continue
		var id: int = c.get_instance_id()
		if c.idle_frozen and c._hover_froze and c._hover_left <= 0.0:
			if not _hover_gone.has(id):
				_hover_gone[id] = now
			elif now - float(_hover_gone[id]) > 3.0:
				flag("ui", "hover freeze stuck", "%s is still frozen by the cursor hover %d s after the cursor left" % [c.display_name, int(now - float(_hover_gone[id]))])
		else:
			_hover_gone.erase(id)

# --- SCENARIO 11: the Miners ---------------------------------------------------------------------------------------------------------------------------------

var _mn_n: int = 1
var _mn_crew: Array = []
var _mn_state: String = "out"
var _mn_t: float = 0.0
var _mn_stay: float = 0.0
var _mn_mark_t: float = 0.0
var _mn_visits: int = 0
var _mn_marked: int = 0
var _mn_unmarked: int = 0
var _mn_saves: int = 0
var _mn_dug0: int = 0
var _mn_torches0: int = 0
var _mn_ore_hauled0: int = 0
var _mn_still: Dictionary = {}
var _mn_claim_since: Dictionary = {}
var _mn_rock: Dictionary = {}
var _mn_tool_since: Dictionary = {}
var _mn_open_since: float = -1.0
var _mn_wait_since: float = -1.0
var _mn_events: Dictionary = {}

# The crew (the friend and n - 1 settlers with the Miner role), the toolbox with a pickaxe for each of them and three torches, the mine room.
func _setup_miners(kind: String) -> void:
	_mn_crew = []
	_mn_state = "out"
	_mn_still = {}
	_mn_claim_since = {}
	_mn_rock = {}
	_mn_tool_since = {}
	_mn_open_since = -1.0
	_mn_wait_since = -1.0
	_mn_events = {}
	_mn_visits = 0
	_mn_marked = 0
	_mn_unmarked = 0
	_mn_saves = 0
	if kind != "miners" or _mine == null:
		return
	var e: Node = get_tree().get_first_node_in_group("mine_entrances")
	# (a warm-up: the first frames of a run are slow, the ships and the crew are still arriving)
	_mn_t = 15.0
	friend.orders.roles.clear()
	friend.orders.toggle_role(&"miner")
	# (the entrance may stand by the shore: the crew starts on dry ground near it)
	var base: Vector2 = _free(e.door_position() + Vector2(-20.0, 50.0), Vector2(90, 40))
	clock._c6_ready_friend(friend, base)
	_mn_crew.append(friend)
	for i in _mn_n - 1:
		var at: Vector2 = base + Vector2(14.0 * float(i + 1), 4.0)
		var s: Node = colony.spawn_settler(&"miner", at)
		await get_tree().process_frame
		clock._c6_ready_friend(s, at)
		s.orders.set_stance(0, s.position)
		s.orders.roles.clear()
		s.orders.toggle_role(&"miner")
		_mn_crew.append(s)
	# a pickaxe each, and only three torches in all: they run out
	for i in _mn_n:
		box.add_item(&"pickaxe", 0)
	for i in 3:
		box.add_item(&"torch", 0)
	_mn_dug0 = _mine.dug_total
	_mn_torches0 = _torch_total()

# Where the torches are: in the boxes, in the pockets of the colonists, set in the mine.
func _torch_total() -> int:
	var n: int = 0
	for b in get_tree().get_nodes_in_group("toolboxes"):
		n += int(b.count_of(&"torch"))
	for c in colony.colonists:
		if is_instance_valid(c) and c.order_ai != null:
			n += int(c.order_ai.pocket_torches)
	if _mine != null and is_instance_valid(_mine):
		n += _mine.torch_cells().size()
	return n

# The scripted player: out -> down (the real door transition) -> marks cells for a while -> up -> a pause -> down again.
func _script_miners(delta: float) -> void:
	if _mine == null or not is_instance_valid(_mine) or player.dead:
		return
	var e: Node = get_tree().get_first_node_in_group("mine_entrances")
	var dm = get_tree().get_first_node_in_group("designation_mode")
	match _mn_state:
		"out":
			_mn_t -= delta
			if _mn_t <= 0.0 and player.state == player.State.FREE and not player.transitioning and not _sleep_fade_running() and not PanelClickOutside.modes_active(get_tree()):
				player.hands.clear()
				player.position = e.door_position()
				player.request_enter(e)
				_mn_state = "entering"
				_mn_t = 30.0
		"entering":
			_mn_t -= delta
			if player.inside_building == e and not player.transitioning:
				_mn_state = "marking"
				_mn_visits += 1
				_mn_stay = rng.randf_range(12.0, 30.0)
				_mn_mark_t = 0.5
			elif _mn_t <= 0.0:
				flag("stuck", "mine entering", "the scripted player could not go down the mine entrance in 30 s")
				_mn_state = "out"
				_mn_t = 10.0
		"marking":
			_mn_stay -= delta
			_mn_mark_t -= delta
			if player.state != player.State.FREE or player.transitioning:
				return
			if _mn_mark_t <= 0.0:
				_mn_mark_t = rng.randf_range(1.5, 4.0)
				_mn_mark_step(dm)
			if _mn_stay <= 0.0:
				_mn_state = "leaving"
				_mn_t = 40.0
		"leaving":
			_mn_t -= delta
			if player.inside_building != null and not player.transitioning:
				var way: Array[Vector2] = _mine.path_world(player.global_position, _mine.door_world())
				if way.size() >= 2 and player.global_position.distance_to(_mine.door_world()) > 20.0 and _mn_t > 2.0:
					player.global_position = player.global_position.move_toward(way[1], 220.0 * delta)
					_mine._last_ok = player.global_position
					return
				player.position = _mine.exit_point_world()
				player._inside_grace = 0.0
			elif player.inside_building == null and not player.transitioning:
				_mn_state = "out"
				_mn_t = rng.randf_range(6.0, 20.0)
			elif _mn_t <= 0.0:
				flag("stuck", "mine leaving", "the scripted player could not come up out of the mine in 40 s")
				_mn_state = "out"

# One marking by the Dig designation (the real mode): a box over rock near the floor, a click on a bare cell, a click on a marked cell (unmarks it), a click on bedrock, a box far from the floor.
func _mn_mark_step(dm) -> void:
	var floors: Array = _mine.floor_cells()
	if floors.is_empty() or dm == null:
		return
	var f: Vector2i = floors[rng.randi() % floors.size()]
	var d: Vector2i = MineInterior.DIRS4[rng.randi() % 4]
	var which: int = rng.randi() % 8
	dm.start(friend, &"dig")
	var before: int = _mine.marks_count()
	match which:
		0, 1, 2:
			var a: Vector2i = f + d
			var b: Vector2i = f + d * (2 + rng.randi() % 3) + Vector2i(rng.randi() % 3 - 1, rng.randi() % 3 - 1)
			dm.drag_begin(_mine.cell_centre(a) + Vector2(-10.0, -10.0))
			dm._to = _mine.cell_centre(b) + Vector2(10.0, 10.0)
			dm.drag_end(_mine.cell_centre(b) + Vector2(10.0, 10.0))
		3, 4:
			dm.apply_box(_mine.cell_centre(f + d), _mine.cell_centre(f + d), false)
		5:
			if _mine.marks_count() > 0:
				var keys: Array = _mine.marks.keys()
				var c: Vector2i = keys[rng.randi() % keys.size()]
				dm.apply_box(_mine.cell_centre(c), _mine.cell_centre(c), false)
		6:
			dm.apply_box(_mine.cell_centre(Vector2i(0, rng.randi() % _mine.rows)), _mine.cell_centre(Vector2i(0, rng.randi() % _mine.rows)), false)
		7:
			# a box over cells far from any floor (never seen, deep in the rock): they wait for the way to open
			var far := Vector2i(rng.randi_range(3, _mine.cols - 4), rng.randi_range(3, _mine.rows - 4))
			dm.apply_box(_mine.cell_centre(far), _mine.cell_centre(far + Vector2i(1, 1)) + Vector2(10.0, 10.0), false)
	dm.leave()
	var after: int = _mine.marks_count()
	_mn_marked += maxi(0, after - before)
	_mn_unmarked += maxi(0, before - after)

func _event_miners() -> void:
	var which: int = rng.randi() % 10
	# (a crew member may have sailed home with a ship: only those still here)
	var here: Array = _mn_crew.filter(func(m) -> bool: return is_instance_valid(m) and not m.dead)
	var who: Node = here[rng.randi() % here.size()] if not here.is_empty() else friend
	_mn_events[which] = int(_mn_events.get(which, 0)) + 1
	if not is_instance_valid(who) or who.dead:
		return
	match which:
		0:
			who.hunger.value = rng.randf_range(10.0, 26.0)
		1:
			# (tired, not yet at 0: a Miner deep in the tunnel needs a walk of some seconds to the door)
			who.rest.value = rng.randf_range(12.0, 20.0)
		2:
			_bb_set_time(clock.day, 0.72)
			_morning_at = _t_run + 70.0
		3:
			# marks off (all the cells of a random box) and on again by script, as the player does from inside
			if _mine.marks_count() > 0:
				var keys: Array = _mine.marks.keys()
				for i in mini(3, keys.size()):
					_mine.unmark_cell(keys[rng.randi() % keys.size()])
			else:
				var f: Array = _mine.floor_cells()
				if not f.is_empty():
					var c: Vector2i = f[rng.randi() % f.size()] + MineInterior.DIRS4[rng.randi() % 4]
					_mine.mark_cell(c)
		4:
			# a worn pickaxe in his hands or in the box
			# (wear only: a durability that goes up would be a mend, which the tool counts flag)
			if who.order_ai.tools.held == &"pickaxe":
				who.order_ai.tools.hands.durability = mini(int(who.order_ai.tools.hands.durability), [30, 24, 20, 10][rng.randi() % 4]) if int(who.order_ai.tools.hands.durability) >= 0 else 20
			else:
				for entry in box.contents:
					if entry["kind"] == &"pickaxe" and rng.randf() < 0.5:
						entry["dur"] = mini(int(entry["dur"]) if int(entry["dur"]) >= 0 else 150, [20, 10, 4][rng.randi() % 3])
				box._refresh()
		5:
			# the game saved and loaded under them (the player is outdoors and still: a load is no part of a door transition)
			if _mn_state != "out" or player.transitioning or player.state != player.State.FREE or _sleep_fade_running():
				return
			var state: Dictionary = colony.workshop_state()
			var parsed: Dictionary = JSON.parse_string(JSON.stringify(state))
			colony.load_workshop(parsed)
			_mn_saves += 1
		6:
			# the player sleeps (the fade and the time skip) outdoors, by the entrance, while the Miners work
			if _mn_state == "out" and player.state == player.State.FREE and player.inside_building == null and not player.transitioning:
				player.position = _mine.building.door_position() + Vector2(-26, 24)
				player.rest.value = 25.0
				player._begin_sleep(clock.sleep_rate_outdoors(), "bugbash: the player sleeps")
		7:
			# Follow or Assist for a while, then Free again
			who.set_stance([1, 2, 3][rng.randi() % 3])
			var who_id: int = who.get_instance_id()
			get_tree().create_timer(rng.randf_range(10.0, 25.0)).timeout.connect(func() -> void:
				var again = instance_from_id(who_id)
				if again != null and is_instance_valid(again) and not again.dead:
					again.set_stance(0))
		8:
			# the ships come and go meanwhile (their events move the player about: only while he is outdoors and not going down)
			if _mn_state == "out" and not player.transitioning and player.inside_building == null:
				await _event_ship()
		9:
			# something loose in the mine for the Hauler / Miner to carry: an ore item or a stone on a floor cell
			var fl: Array = _mine.floor_cells()
			if not fl.is_empty():
				var cell: Vector2i = fl[rng.randi() % fl.size()]
				var Items = load("res://scripts/items.gd")
				var kind_made: StringName = &"flat_stone"
				var at: Vector2 = _mine.cell_centre(cell) + Vector2(0.0, 8.0)
				var it: Node2D = Items.spawn(kind_made, world, at)
				it.position = at
				_supplied_ids[it.get_instance_id()] = true

func _mn_name(c) -> String:
	return String(c.display_name) if is_instance_valid(c) else "?"

# Every second.
func _check_miners() -> void:
	if _mine == null or not is_instance_valid(_mine) or _mn_crew.is_empty():
		return
	var now: float = _t_run
	var rect: Rect2 = _mine.rect_world()
	var vg = get_tree().get_first_node_in_group("colonist_view_guard")
	# --- everybody in the mine
	for c in colony.colonists:
		if not is_instance_valid(c) or c.dead:
			continue
		var id: int = c.get_instance_id()
		if not rect.has_point(c.position):
			_mn_still.erase(id)
			_mn_rock.erase(id)
			continue
		var ai = c.order_ai
		# in rock (two checks in a row: a step between two frames is not a place to stand)
		if not _mine._foot_ok(c.position):
			if int(_mn_rock.get(id, 0)) >= 1:
				flag("stuck", "colonist in rock", "%s is at %s, cell %s (%s), his feet are not on the floor; job %s" % [_mn_name(c), str(c.position.round()), str(_mine.cell_of(c.position)), str(_mine.kind_at(_mine.cell_of(c.position))), ai.work_job.describe() if ai.work_job != null else "none"])
			_mn_rock[id] = int(_mn_rock.get(id, 0)) + 1
		else:
			_mn_rock[id] = 0
		# stuck in the mine: nothing moves, nothing is struck, nothing is dug for more than 60 s
		var rec: Dictionary = _mn_still.get(id, {})
		var moved: bool = rec.is_empty() or (rec["pos"] as Vector2).distance_to(c.position) > 3.0
		if rec.is_empty() or moved or int(rec["strikes"]) != ai.strikes or int(rec["dug"]) != _mine.dug_total or c.state != c.State.ORDERED or c.is_asleep():
			_mn_still[id] = {"pos": c.position, "since": now, "strikes": ai.strikes, "dug": _mine.dug_total}
		elif now - float(rec["since"]) > 60.0:
			flag("stuck", "stuck in the mine", "%s has stood at %s in the mine for %d s doing nothing (state %s, job %s, stance %s, held '%s', carrying '%s', needs %s)" % [_mn_name(c), str(c.position.round()), int(now - float(rec["since"])), str(c.State.keys()[c.state]), ai.work_job.describe() if ai.work_job != null else "none", str(c.orders.name_now()), ai.tools.held, str(ai.carrying), ai.mine_needs])
			_mn_still[id] = {"pos": c.position, "since": now, "strikes": ai.strikes, "dug": _mine.dug_total}
	# --- claims: every claim is a cell somebody is working on
	for cell in _mine.claims.keys():
		var holder = _mine.claims[cell]
		var ok: bool = false
		if is_instance_valid(holder) and not holder.dead:
			var wj = holder.order_ai.work_job
			var aj = holder.order_ai.assist_cook
			ok = (wj != null and wj.get("cell") == cell and wj.get("room") != null) or (aj != null and aj.get("cell") == cell and aj.get("room") != null)
		if ok:
			_mn_claim_since.erase(cell)
		elif not _mn_claim_since.has(cell):
			_mn_claim_since[cell] = now
		elif now - float(_mn_claim_since[cell]) > 3.0:
			flag("claims", "mine claim left", "the cell %s is claimed by %s but nobody is digging it (his job: %s)" % [str(cell), _mn_name(holder), (holder.order_ai.work_job.describe() if holder.order_ai.work_job != null else "none") if is_instance_valid(holder) else "gone"])
			_mn_claim_since[cell] = now
	for cell in _mn_claim_since.keys():
		if not _mine.claims.has(cell):
			_mn_claim_since.erase(cell)
	# a claim on a mark that is gone, or on a cell that is no longer rock
	for cell in _mine.claims.keys():
		if not _mine.marks.has(cell) or not _mine.is_diggable_kind(cell):
			if not _mn_claim_since.has(cell):
				_mn_claim_since[cell] = now
	# --- marks that wait for the way to open: the Orders panel says so
	var waiting: int = _mine.waiting_count()
	if waiting > 0 and friend.orders_panel != null:
		var summary: String = friend.orders_panel.dig_summary()
		if not summary.contains("waiting for the way to open") or not summary.contains(str(_mine.marks_count())):
			flag("ui", "waiting marks not reported", "%d mark(s) wait for the way to open but the Orders panel says '%s'" % [waiting, summary])
	# --- a mark nobody digs while a free Miner could
	var open_marks: int = _mine.open_count()
	var someone_digging: bool = not _mine.claims.is_empty()
	var free_miner = null
	for c in _mn_crew:
		if is_instance_valid(c) and not c.dead and c.orders.stance == c.Orders.Stance.FREE and c.state == c.State.IDLE and c.order_ai.work_job == null and c.hunger.value > 40.0 and c.rest.value > 40.0 and c.order_ai.tools.held == &"" and c.order_ai.carrying.is_empty() and c.order_ai.tools.has_source(&"pickaxe") and not clock.is_night():
			free_miner = c
	if open_marks > 0 and not someone_digging and free_miner != null:
		# (could he claim one? asked and let go again at once)
		var got: Dictionary = _mine.claim_cell(free_miner, free_miner.position, Vector2.INF, INF, free_miner.order_ai.mine_skip)
		if not got.is_empty():
			_mine.release_claims_of(free_miner)
			if _mn_open_since < 0.0:
				_mn_open_since = now
			elif now - _mn_open_since > 100.0:
				flag("jobs", "mark nobody digs", "%d mark(s) can be dug, %s is free (idle, pickaxe in the box) and nobody has dug for 100 s (his fail text '%s', skips %s)" % [open_marks, _mn_name(free_miner), free_miner.order_ai.fail_text, str(free_miner.order_ai.mine_skip)])
				_mn_open_since = now
		else:
			_mn_open_since = -1.0
	else:
		_mn_open_since = -1.0
	# --- a tool left in the mine
	var Items = load("res://scripts/items.gd")
	var seen_ids: Dictionary = {}
	for it in get_tree().get_nodes_in_group("ground_items"):
		if is_instance_valid(it) and not it.is_queued_for_deletion() and rect.has_point(it.global_position) and Items.is_tool(it.kind):
			var iid: int = it.get_instance_id()
			seen_ids[iid] = true
			if not _mn_tool_since.has(iid):
				_mn_tool_since[iid] = now
			elif now - float(_mn_tool_since[iid]) > 5.0:
				flag("items", "tool left in the mine", "a %s lies in the mine at %s (for %d s)" % [it.kind, str(it.global_position.round()), int(now - float(_mn_tool_since[iid]))])
				_mn_tool_since[iid] = now + 1000.0
	for iid in _mn_tool_since.keys():
		if not seen_ids.has(iid):
			_mn_tool_since.erase(iid)
	# --- torches: what there was is in the boxes, the pockets and the mine
	var total: int = _torch_total()
	var carried_by_player: int = 1 if player.held_tool == &"torch" else 0
	if total + carried_by_player != _mn_torches0:
		if int(_mn_events.get("torch_off", 0)) >= 2:
			flag("items", "torches:%d>%d" % [_mn_torches0, total], "there were %d torches (boxes, pockets, set in the mine) and now there are %d" % [_mn_torches0, total])
			_mn_torches0 = total + carried_by_player
			_mn_events["torch_off"] = 0
		else:
			_mn_events["torch_off"] = int(_mn_events.get("torch_off", 0)) + 1
	else:
		_mn_events["torch_off"] = 0

# --- Scenario 13: saving and loading (save_system.gd) ---------------------------------------------------------------------------------------------------------
# A short game with a handful of colonists, interfered with all the time (roles, stances, sleep, ships and letters, marks, blueprints, the mine, dragging); every so often it is saved, the world
# is thrown away, the save is loaded and compared: the state read from the new world and the tools in it must be what they were. Then play goes on in the loaded world under all the usual checks.

var _sv_saves: int = 0
var _sv_skipped: int = 0
var _sv_asleep: int = 0
var _sv_letters: int = 0
var _sv_busy: int = 0
var _sv_capture_ms: float = 0.0
var _sv_load_ms: float = 0.0
var _sv_bytes: int = 0

func _sv_differences(a: Variant, b: Variant, path: String, out: Array) -> void:
	if out.size() >= 5:
		return
	if a is Dictionary and b is Dictionary:
		for k in a:
			if not b.has(k):
				out.append("%s/%s gone" % [path, k])
			else:
				_sv_differences(a[k], b[k], "%s/%s" % [path, k], out)
		for k in b:
			if not a.has(k):
				out.append("%s/%s new" % [path, k])
	elif a is Array and b is Array:
		if a.size() != b.size():
			out.append("%s had %d, now %d" % [path, a.size(), b.size()])
		for i in mini(a.size(), b.size()):
			_sv_differences(a[i], b[i], "%s[%s]" % [path, str(a[i]["id"]) if a[i] is Dictionary and a[i].has("id") else str(i)], out)
	elif str(a) != str(b):
		out.append("%s: %s -> %s" % [path, str(a).left(80), str(b).left(80)])

# The "big" start's things (the kit), remembered as where they stand and found again in the loaded world.
func _sv_places(value: Variant) -> Variant:
	if value is Dictionary:
		var d: Dictionary = {}
		for k in value:
			d[k] = _sv_places(value[k])
		return d
	if typeof(value) == TYPE_OBJECT:
		if is_instance_valid(value) and value is Node2D:
			return {"~node": (value.get_script() as Script).resource_path if value.get_script() != null else "", "~at": value.global_position}
		return null
	return value

func _sv_found(value: Variant) -> Variant:
	if value is Dictionary and value.has("~node"):
		var best: Node = null
		var best_d: float = 2.0
		for n in world.find_children("*", "Node2D", true, false):
			if n.get_script() != null and (n.get_script() as Script).resource_path == value["~node"] and n.global_position.distance_to(value["~at"]) < best_d:
				best_d = n.global_position.distance_to(value["~at"])
				best = n
		return best
	if value is Dictionary:
		var d: Dictionary = {}
		for k in value:
			var found: Variant = _sv_found(value[k])
			if found != null:
				d[k] = found
		return d
	return value

# Everything of the bug-bash that held on to a node of the old world takes the new one's.
func _sv_rebind() -> void:
	clock = get_tree().get_first_node_in_group("game_clock")
	colony = get_tree().get_first_node_in_group("colony")
	player = get_tree().get_first_node_in_group("player")
	friend = null
	for c in colony.colonists:
		if c.is_friend:
			friend = c
	if friend == null and not colony.colonists.is_empty():
		friend = colony.colonists[0]
	box = get_tree().get_first_node_in_group("toolboxes")
	if not colony.colonist_removed.is_connected(_on_colonist_removed):
		colony.colonist_removed.connect(_on_colonist_removed)
	clock._c7_quiet_npcs(world, true)
	var picker_node: Node = get_tree().get_first_node_in_group("colonist_picker")
	if picker_node != null:
		picker_node.override_world = Vector2(-9999.0, -9999.0)
	var vg = get_tree().get_first_node_in_group("colonist_view_guard")
	if vg != null:
		vg.set_process(false)
	_supplied_ids = {}
	_msg_pending = {}
	_msg_until = -1.0
	_tool_msg_until = -1.0
	_settler_move = {}
	_ship_state_since = {}
	_filling_since = {}
	_seedless_since = -1.0

func _sv_round_trip() -> void:
	if SaveSystem.can_save(world) != "" or friend == null or friend.dead:
		_sv_skipped += 1
		return
	var letter: bool = Ui.reading_letter
	var asleep: bool = player.state == player.State.SLEEPING
	var busy: int = colony.colonists.filter(func(c) -> bool: return c.order_ai.work_job != null).size()
	Ui.hold_pause = true
	Ui.update_pause()
	var before: Dictionary = WorldSaver.capture(world)
	var tools_before: Dictionary = _count_items()
	var made: Dictionary = SaveSystem.save(world, "slot1", "bugbash", true)
	var read: Dictionary = SaveFiles.read("slot1")
	if not bool(made.get("ok", false)) or not bool(read["ok"]):
		flag("save", "write", "the game could not be saved and read back: %s %s" % [made.get("error", ""), read["error"]])
		Ui.hold_pause = false
		Ui.update_pause()
		return
	var places: Dictionary = _sv_places(kit)
	var loaded: Dictionary = await SaveSystem.replace_world(get_tree(), world, self, read["state"], true)
	world = loaded["world"]
	_sv_rebind()
	kit = _sv_found(places)
	var after: Dictionary = WorldSaver.capture(world)
	var tools_after: Dictionary = _count_items()
	var diff: Array = []
	_sv_differences(before, after, "", diff)
	if not diff.is_empty():
		flag("save", "differs:" + str(diff[0]).left(40), "the loaded game differs from the saved one: %s" % str(diff))
	if OS.get_environment("BB_TRACE") != "":
		_note("trace: save %d, tools %s, held %s" % [_sv_saves + 1, str(tools_after), str(colony.colonists.map(func(c) -> String: return "%s:%s" % [c.display_name, c.order_ai.tools.held]))])
	if str(tools_before) != str(tools_after):
		flag("save", "tools", "the tools in the world changed over a load: %s -> %s" % [str(tools_before), str(tools_after)])
	if not bool(loaded["ok"]):
		flag("save", "problems", "loading reported: %s" % str(loaded["problems"]))
	if letter != Ui.reading_letter:
		flag("save", "letter", "a letter open at the save was %s after the load" % ("not open" if letter else "open"))
	if asleep != (player.state == player.State.SLEEPING):
		flag("save", "sleep", "the player was %s at the save and is not after the load" % ("asleep" if asleep else "awake"))
	_sv_saves += 1
	_sv_asleep += 1 if asleep else 0
	_sv_letters += 1 if letter else 0
	_sv_busy += busy
	_sv_capture_ms = maxf(_sv_capture_ms, float(made.get("capture_ms", 0.0)))
	_sv_load_ms = maxf(_sv_load_ms, float(loaded["ms"]))
	_sv_bytes = maxi(_sv_bytes, int(SaveSystem.last_save.get("bytes", 0)))
	Ui.hold_pause = false
	Ui.update_pause()
	if friend != null:
		_reset_checks()

func _sv_event() -> void:
	var here: Array = colony.colonists.filter(func(c) -> bool: return is_instance_valid(c) and not c.dead)
	if here.is_empty() or player.state != player.State.FREE:
		return
	var who: Node = here[rng.randi() % here.size()]
	match rng.randi() % 10:
		0:
			if not who.fear.active:
				who.orders.roles.clear()
				who.orders.roles.append(ROLES[rng.randi() % ROLES.size()])
		1:
			who.set_stance([0, 0, 1, 2, 3][rng.randi() % 5])
		2:
			if player.inside_building == null and not player.transitioning and not player.hands_occupied():
				player.rest.value = 22.0
				player._begin_sleep(clock.sleep_rate_outdoors(), "bugbash: the player sleeps")
		3:
			colony.ship.call_ship_now()
		4:
			var standing: Array = get_tree().get_nodes_in_group("trees").filter(func(t) -> bool: return t.is_standing())
			if not standing.is_empty():
				var task: Dictionary = colony.anyone.orders.ensure_task(&"chop")
				var pick: Node = standing[rng.randi() % standing.size()]
				if not task["trees"].has(pick):
					task["trees"].append(pick)
		5:
			var mine: Node = get_tree().get_first_node_in_group("mine_entrances")
			if mine != null and not who.fear.active:
				var room: MineInterior = mine.get_interior()
				for f in room.floor_cells():
					var next: Vector2i = f + MineInterior.DIRS4[rng.randi() % 4]
					if room.is_diggable_kind(next) and room.marks_count() < 6:
						room.mark_cell(next)
				who.orders.roles.clear()
				who.orders.roles.append(&"miner")
		6:
			if player.inside_building == null and not player.hands_occupied() and not player.dragger.is_dragging():
				var stones: Array = get_tree().get_nodes_in_group("large_stones").filter(func(s) -> bool: return not s.is_claimed() and s.global_position.x < 1500.0)
				if not stones.is_empty():
					var s: Node2D = stones[rng.randi() % stones.size()]
					player.position = s.position + Vector2(-14, 2)
					player.take_stone(s)
		7:
			if player.dragger.is_dragging():
				player.drop_log()
			elif colony.colonists.size() < 8:
				colony.spawn_settler(SettlerData.random_background(rng), _ashore_spot())
		8:
			if get_tree().get_nodes_in_group("buildings").size() < 8:
				var type: String = ["table", "crate", "grinding_stone", "campfire", "torch"][rng.randi() % 4]
				var bp: Node2D = (load("res://scenes/Building.tscn") as PackedScene).instantiate()
				bp.building_type = load("res://assets/%s_type.tres" % type)
				bp.position = _free(_supply_here() + Vector2(rng.randf_range(-90.0, 90.0), rng.randf_range(-60.0, 60.0)), Vector2(44, 30))
				world.add_child(bp)
		9:
			who.hunger.value = rng.randf_range(15.0, 35.0)
			if rng.randf() < 0.4:
				_bb_set_time(clock.day, 0.66)
				_morning_at = _t_run + 60.0

func _run_saveload(st: String) -> void:
	state_name = st
	_sv_saves = 0
	_sv_skipped = 0
	_sv_asleep = 0
	_sv_letters = 0
	_sv_busy = 0
	await _new_world(st)
	Engine.time_scale = speed
	_play_roles = ROLES
	_fear_kind = false
	_setup_mine("saveload")
	_setup_chain("saveload", false)
	await _setup_miners("saveload")
	for i in 4:
		var c: Node = colony.spawn_settler(SettlerData.random_background(rng), _ashore_spot() + Vector2(float(i) * 9.0 - 14.0, 0.0))
		c.fear.calm()
		c.orders.roles.clear()
		c.orders.roles.append([&"lumberjack", &"hauler", &"builder", &"farmer"][i])
	friend.orders.roles.append(&"sawyer")
	_morning_at = -1.0
	_carry_end_at = -1.0
	_panel_end_at = -1.0
	_panel_hold = false
	_placed_bps = []
	_reset_checks()
	_note("run %d: %s on the %s start (saving and loading)" % [_runs, scenario_name, st])
	_t_run = 0.0
	var next_supply: float = 0.0
	var next_event: float = 8.0
	var next_save: float = 15.0
	var real0: int = Time.get_ticks_msec()
	# (the run's length is the time played, not the clock's: the player's sleeps move the clock a long way in a moment)
	while _t_run < minutes * 60.0 and Time.get_ticks_msec() - real0 < 30 * 60 * 1000:
		await get_tree().process_frame
		if friend == null or not is_instance_valid(friend):
			break
		var ff: Node = get_node_or_null("/root/FastForward")
		if (ff == null or not ff.locked) and not is_equal_approx(Engine.time_scale, speed):
			Engine.time_scale = speed
		var delta: float = get_process_delta_time()
		_t_run += delta
		_check_frame(delta)
		_sec_left -= delta
		if _sec_left <= 0.0:
			_sec_left = 1.0
			_check_second()
		if _t_run >= next_supply:
			next_supply = _t_run + 25.0
			await _supply()
		if _t_run >= next_event:
			_sv_event()
			next_event = _t_run + rng.randf_range(5.0, 12.0)
		if _morning_at >= 0.0 and _t_run >= _morning_at:
			_morning_at = -1.0
			_bb_set_time(clock.day + 1, 0.1)
		# (every half minute or so; at once while the player sleeps or a letter is open, once for each)
		var odd_moment: bool = _t_run >= next_save - 20.0 and (player.state == player.State.SLEEPING or Ui.reading_letter) and rng.randf() < 0.05
		if _t_run >= next_save or odd_moment:
			next_save = _t_run + rng.randf_range(25.0, 45.0)
			await _sv_round_trip()
		else:
			_read_letter_tick(delta)
		if friend.dead:
			flag("needs", "friend dead", "the friend died (hunger %.0f rest %.0f)" % [friend.hunger.value, friend.rest.value])
			break
	Engine.time_scale = 1.0
	_collect_errors()
	if _sv_saves < 6:
		flag("save", "too few", "only %d save-and-load round(s) were made (%d put off)" % [_sv_saves, _sv_skipped])
	_note("save run: %d save-and-load rounds (%d with the player asleep, %d with a letter open, %d colonist jobs under way in all), %d put off; capture up to %.1f ms, load up to %.0f ms, state up to %.1f KB; %d colonist(s) at the end" % [_sv_saves, _sv_asleep, _sv_letters, _sv_busy, _sv_skipped, _sv_capture_ms, _sv_load_ms, _sv_bytes / 1024.0, colony.colonists.size()])
	_note("run %d done: %.0f game seconds in %.0f real seconds" % [_runs, _t_run, (Time.get_ticks_msec() - real0) / 1000.0])
	_stats[scenario_name + "/" + st] = {"game_s": _t_run}

# --- Scenario 12: the first day's fear (colonist_fear.gd) ---------------------------------------------------------------------------------------------------

var _fear_kind: bool = false
var _fear_stat: Dictionary = {}
var _fear_still: float = 0.0
var _fear_player_at: Vector2 = Vector2.INF
var _fear_on_door: Dictionary = {}
# Per Frightened one who is far from a standing player: the distance when the watch began and how long it has gone on.
var _fear_far: Dictionary = {}
var _fear_seen_roles: Dictionary = {}
var _fear_out_at: float = -1.0

func _setup_fear() -> void:
	_fear_stat = {"orders refused": 0, "marks": 0, "visits": 0, "sleeps": 0, "calmed by key": 0, "lines": 0, "letters": 0}
	_fear_still = 0.0
	_fear_player_at = Vector2.INF
	_fear_on_door = {}
	_fear_seen_roles = {}
	_fear_out_at = -1.0
	_fear_far = {}
	# (headless, the window is tiny: the bubble checks want the game's own 480 x 270)
	if DisplayServer.get_name() == "headless":
		get_window().size = Vector2i(480, 270)
	# (the fixed start has no 'Get off': the friend is frightened here as if he had just stepped ashore)
	if not friend.fear.active:
		friend.fear.start()

func _fear_people() -> Array:
	return colony.colonists.filter(func(c) -> bool: return is_instance_valid(c) and not c.dead and c.fear.active)

func _check_fear() -> void:
	var tree: SceneTree = get_tree()
	var out: bool = player.inside_building == null and player.visible
	if _fear_player_at != Vector2.INF and player.position.distance_to(_fear_player_at) < 4.0 and out and player.state == player.State.FREE:
		_fear_still += 1.0
	else:
		_fear_still = 0.0
	_fear_player_at = player.position
	var bm: Node = tree.get_first_node_in_group("build_mode")
	for c in _fear_people():
		var ai = c.order_ai
		if not _fear_seen_roles.has(c):
			_fear_seen_roles[c] = c.orders.roles.duplicate()
		if ai.work_job != null or ai.assist_cook != null or ai.tools.held != &"" or not ai.carrying.is_empty() or ai.dragger.is_dragging() or c.work_claim != null:
			flag("jobs", "scared works", "%s is Frightened but works (job '%s', tool '%s', carrying %s)" % [c.display_name, ai.work_job.describe() if ai.work_job != null else "-", ai.tools.held, str(ai.carrying)])
		for g in ["trees", "buildings", "pit_saws"]:
			for n in tree.get_nodes_in_group(g):
				if "claimed_by" in n and n.claimed_by == c:
					flag("claims", "scared claim", "%s is Frightened and holds a claim on a %s" % [c.display_name, g])
		if c.orders.stance != c.Orders.Stance.FREE or not c.orders.tasks.is_empty() or c.orders.roles != _fear_seen_roles[c]:
			flag("ui", "scared orders", "%s is Frightened but his orders changed (stance %d, roles %s, %d tasks)" % [c.display_name, c.orders.stance, str(c.orders.roles), c.orders.tasks.size()])
		if c.fear.remaining() > clock.day_length * ColonistFear.FEAR_DURATION_DAYS + 1.0:
			flag("needs", "scared too long", "%s has %.0f clock-seconds of fear left, more than the whole of it" % [c.display_name, c.fear.remaining()])
		var up: bool = c.state == c.State.ORDERED and c.visible and not ai.sleepy and not ai.boarding and not ai.mine_needs and not c.idle_frozen
		# (far from a player who stands still, and not coming nearer: twenty seconds with less than two cells gained)
		var away: float = c.position.distance_to(player.position)
		if up and _fear_still >= 5.0 and not _in_interior(c.position) and away > 5.0 * 32.0 and not c.wants_ship():
			var watch: Dictionary = _fear_far.get(c, {"d": away, "for": 0.0})
			watch["for"] += 1.0
			if watch["d"] - away >= 64.0:
				watch = {"d": away, "for": 0.0}
			elif watch["for"] >= 20.0:
				flag("stuck", "scared left behind", "%s is Frightened, %d px from the player (who stands still) and not coming nearer for %d s, at %s (status '%s')" % [c.display_name, int(away), int(watch["for"]), str(c.position.round()), ai.status])
				watch = {"d": away, "for": 0.0}
			_fear_far[c] = watch
		else:
			_fear_far.erase(c)
		var door_now: bool = up and c.waypoints.is_empty() and not _in_interior(c.position) and bm != null and bm.door_points().any(func(d) -> bool: return bm.door_strip(d).has_point(c.position))
		_fear_on_door[c] = (int(_fear_on_door.get(c, 0)) + 1) if door_now else 0
		if int(_fear_on_door[c]) >= 6:
			flag("stuck", "scared on a door", "%s stands on a doorstep at %s (status '%s', player %s)" % [c.display_name, str(c.position.round()), ai.status, "indoors" if player.inside_building != null else "outdoors"])
	for c in colony.colonists:
		if is_instance_valid(c) and not c.fear.active:
			_fear_seen_roles.erase(c)
	_fear_stat["lines"] = 0
	for c in colony.colonists:
		if is_instance_valid(c):
			_fear_stat["lines"] += c.fear.lines_said

func _check_bubbles() -> void:
	if colony == null or colony.bubbles == null:
		return
	var shown: Array = colony.bubbles.bubbles.filter(func(b) -> bool: return is_instance_valid(b) and b.visible)
	var speakers: Array = []
	for b in colony.bubbles.bubbles:
		if speakers.has(b.who):
			flag("ui", "two bubbles", "%s has two speech bubbles" % b.who.display_name)
		speakers.append(b.who)
	if Ui.reading_letter and colony.bubbles.shown() and not shown.is_empty() and get_tree().paused:
		_fear_letter_frames += 1
		if _fear_letter_frames > 2:
			flag("ui", "bubble over letter", "a speech bubble is shown while a letter is open")
	else:
		_fear_letter_frames = 0
	var screen := Rect2(Vector2.ZERO, Ui.screen_size())
	for i in shown.size():
		var a: Rect2 = Rect2(shown[i].position, shown[i].size)
		if not screen.grow(1.0).encloses(a):
			flag("ui", "bubble off screen", "a speech bubble lies outside the window: %s" % str(a))
		for j in i:
			if a.grow(-1.0).intersects(Rect2(shown[j].position, shown[j].size).grow(-1.0)):
				flag("ui", "bubbles overlap", "two speech bubbles lie over one another: %s and %s" % [str(a), str(Rect2(shown[j].position, shown[j].size))])

var _fear_letter_frames: int = 0

func _event_fear() -> void:
	var tree: SceneTree = get_tree()
	var scared: Array = _fear_people()
	# (out of a building again after a while)
	if _fear_out_at >= 0.0 and _t_run >= _fear_out_at and player.inside_building != null and not player.transitioning and player.state == player.State.FREE:
		_fear_out_at = -1.0
		player.request_leave()
		return
	match rng.randi() % 8:
		0, 1:
			# an order of every kind to a Frightened one: refused, nothing changes
			if scared.is_empty():
				return
			var c = scared[rng.randi() % scared.size()]
			var before: Array = [c.orders.stance, c.orders.roles.duplicate(), c.orders.tasks.size(), c.leave_ordered]
			c.set_stance(rng.randi_range(1, 3))
			var mode: Node = tree.get_first_node_in_group("designation_mode")
			mode.start(c, &"chop")
			if mode.active:
				flag("ui", "scared designation", "the designation mode started for the Frightened %s" % c.display_name)
				mode.finish()
			load("res://scripts/mine_jobs.gd").give_order(c, false)
			if player.inside_building == null and not PanelClickOutside.modes_active(tree) and not get_tree().paused and c.talk_block_reason() == "":
				c.orders_panel.open_for(player)
				await tree.process_frame
				await tree.process_frame
				if c.orders_panel.is_open and c.fear.active:
					c.orders_panel.choose(2)
					c.orders_panel._toggle_role(&"cook")
					c.orders_panel._start_task(&"build")
					c.orders_panel._confirm_send_home() if false else c.orders_panel._send_home_pressed()
					c.orders_panel._clear()
					var enabled: Array = c.orders_panel._column.find_children("*", "Button", true, false).filter(func(b) -> bool: return not b.disabled and b.is_visible_in_tree())
					if not enabled.is_empty():
						flag("ui", "scared panel", "%d control(s) of a Frightened colonist's panel are enabled" % enabled.size())
				if c.orders_panel.is_open:
					c.orders_panel.close()
			if is_instance_valid(c) and c.fear.active and before != [c.orders.stance, c.orders.roles, c.orders.tasks.size(), c.leave_ordered]:
				flag("jobs", "scared ordered", "an order stuck to the Frightened %s" % c.display_name)
			_fear_stat["orders refused"] += 1
		2:
			# marks for "Anyone" and for a calm one: the Frightened are passed over
			var mode2: Node = tree.get_first_node_in_group("designation_mode")
			var trees: Array = tree.get_nodes_in_group("trees").filter(func(x) -> bool: return x.is_standing())
			if trees.is_empty() or mode2 == null:
				return
			var tr: Node2D = trees[rng.randi() % trees.size()]
			var calm: Array = colony.colonists.filter(func(x) -> bool: return is_instance_valid(x) and not x.dead and not x.fear.active)
			var who = colony.anyone if calm.is_empty() or rng.randf() < 0.6 else calm[rng.randi() % calm.size()]
			mode2.start(who, &"chop")
			mode2.apply_box(tr.global_position + Vector2(0, -8), tr.global_position + Vector2(0, -8), false)
			mode2.finish()
			_fear_stat["marks"] += 1
		3:
			# (an awake one: a sleeper does not get up to eat)
			var awake: Array = scared.filter(func(x) -> bool: return not x.is_asleep())
			if awake.is_empty():
				return
			var c3 = awake[rng.randi() % awake.size()]
			c3.hunger.value = rng.randf_range(15.0, 30.0)
			if rng.randf() < 0.5:
				c3.rest.value = rng.randf_range(5.0, 14.0)
		4:
			# the player walks off: into a house, the storage or the mine, or to another place
			if player.state != player.State.FREE or player.transitioning:
				return
			if player.inside_building != null:
				player.request_leave()
				return
			var hosts: Array = tree.get_nodes_in_group("buildings").filter(func(b) -> bool: return b.state == b.State.BUILT and b.capacity > 0)
			hosts.append_array(tree.get_nodes_in_group("storages"))
			hosts.append_array(tree.get_nodes_in_group("mine_entrances"))
			if not hosts.is_empty() and rng.randf() < 0.5:
				var host: Node2D = hosts[rng.randi() % hosts.size()]
				player.position = host.door_position()
				player.request_enter(host)
				_fear_out_at = _t_run + rng.randf_range(15.0, 40.0)
				_fear_stat["visits"] += 1
			else:
				var anchor: Vector2 = scared[0].position if not scared.is_empty() and not _in_interior(scared[0].position) else friend.position
				if not _in_interior(anchor):
					# (well inside the map: at its edges the camera is clamped, which the camera check would report)
					var want: Vector2 = anchor + Vector2(rng.randf_range(-180.0, 180.0), rng.randf_range(-120.0, 150.0))
					var spot: Vector2 = _free(want.clamp(Vector2(200.0, 160.0), Vector2(440.0, 480.0)), Vector2(30, 24))
					if not WaterMap.is_ocean(WaterMap.tile_of(spot)):
						player.position = spot
		5:
			# (now and then only: a night's sleep skip takes a large part of the day of fear with it)
			if player.state == player.State.FREE and player.inside_building == null and not player.transitioning and rng.randf() < 0.3:
				player.rest.value = 20.0
				player._begin_sleep(clock.sleep_rate_outdoors(), "bugbash: the player sleeps")
				_fear_stat["sleeps"] += 1
		6:
			if rng.randf() < 0.12:
				_fear_stat["calmed by key"] += colony.calm_everyone()
			elif rng.randf() < 0.25 and colony.colonists.size() < 10:
				colony.spawn_settler(SettlerData.random_background(rng), _ashore_spot())
		7:
			_fear_stat["letters"] += 1
			await _exercise_letter_panel()

# BB_PROBE=1: every converted lookup asked both ways (SpatialIndex.full_scan) on the live game, once a second, from where the people stand.
var probe_asked: int = 0

func _probe_same(name: String, f: Callable) -> void:
	SpatialIndex.full_scan = true
	var old: String = str(_probe_plain(f.call()))
	SpatialIndex.full_scan = false
	var new: String = str(_probe_plain(f.call()))
	probe_asked += 1
	if old != new:
		flag("errors", "probe " + name, "lookup '%s' differs: old %s | new %s" % [name, old.left(200), new.left(200)])

func _probe_plain(v):
	match typeof(v):
		TYPE_OBJECT:
			return "#%d" % v.get_instance_id() if is_instance_valid(v) else "null"
		TYPE_ARRAY:
			return v.map(func(e): return _probe_plain(e))
		TYPE_DICTIONARY:
			var out: Dictionary = {}
			for k in v:
				out[_probe_plain(k)] = _probe_plain(v[k])
			return out
	return v

func _probe() -> void:
	var tree: SceneTree = get_tree()
	var Logi = load("res://scripts/logistics.gd")
	var Work = load("res://scripts/work_jobs.gd")
	var Beds = load("res://scripts/bed_finder.gd")
	var Ground = load("res://scripts/ground_placement.gd")
	var Water = load("res://scripts/water_map.gd")
	var Mine = load("res://scripts/mine_jobs.gd")
	for who in colony.colonists:
		if not is_instance_valid(who) or who.dead:
			continue
		var at: Vector2 = who.position
		_probe_same("loose logs", func(): return Logi.loose_logs(tree))
		_probe_same("crate items", func(): return Logi.crate_items(tree))
		_probe_same("plank source", func(): return Logi.plank_source(tree, at))
		_probe_same("log destination", func(): return Logi.log_destination(tree, at, true))
		_probe_same("large stone", func(): return Logi.nearest_stone(tree, at))
		for kind in [&"branch", &"flat_stone", &"clay", &"charcoal", &"iron_ore", &"saw_blade", &"bloom"]:
			_probe_same("material %s" % kind, func(): return Logi.material_source(tree, kind, at))
		_probe_same("stray tools", func(): return Logi.stray_tools(tree, at))
		_probe_same("bed", func(): return Beds.choose(tree, who, at, who.home if "home" in who else null))
		_probe_same("bed anywhere", func(): return Beds.choose(tree, who, at, null))
		if "eat" in who and who.eat != null:
			_probe_same("ripe bush", func(): return who.eat._find_ripe_bush())
		if who.order_ai != null and who.order_ai.tools != null:
			for tool in [&"axe", &"hammer", &"shovel", &"hoe", &"sickle", &"seed_bag", &"bucket", &"fire_starter", &"pickaxe"]:
				_probe_same("tool %s" % tool, func(): return who.order_ai.tools.source_for(tool))
		_probe_same("haul order", func():
			var tried: Array = []
			Work.haul_try(who, Rect2(), func(cand):
				tried.append(cand["node"])
				return true if tried.size() >= 6 else null)
			return tried)
		_probe_same("free ground", func(): return Ground.find_free_ground_near(tree, at, Vector2(14, 10)))
		_probe_same("rect blocked", func(): return Footprints.rect_blocked(tree, Rect2(at - Vector2(4, 2), Vector2(8, 4))))
		_probe_same("fresh water", func(): return Water.find_fresh_water_near(at))
		_probe_same("mine things", func(): return Mine.hauler_items(who))
	for forge in tree.get_nodes_in_group("forges"):
		for kind in [&"iron_ingot", &"branch", &"iron_ore", &"charcoal"]:
			_probe_same("forge stock %s" % kind, func(): return forge._loose(kind))
