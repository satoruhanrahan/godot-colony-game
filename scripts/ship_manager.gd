class_name ShipManager
extends Node

const WaterMap = preload("res://scripts/water_map.gd")

# THE SHIP, THE LETTERS AND THE SETTLERS. Ships are the only link to the home country: one comes every ship_interval_days game days (the first on first_ship_day),
# slides in, docks for one game day and slides out again. It is the only way settlers come and the only way colonists go.
#
#   AWAY -> ARRIVING (sliding in) -> DOCKED (the letter is delivered, the settlers agreed on the last reply walk off, colonists who want to go board) -> DEPARTING
#   (sliding out; the reply goes with it) -> AWAY.
#
# THE LETTER and the REPLY BY RETURN: each ship brings a letter. It says how many people the sender can send on the NEXT ship (offer(), 1 to 4: the more colonists the
# colony has, the smaller the offer) and who they would be ("two farmers and a carpenter"). The player answers with how many to accept (0 to the offer); the reply
# leaves with the departing ship and decides how many come on the ship after it. No reply before it sails = 0, and the next letter says so.
#
# TWO WAYS TO ARRIVE (mode). With a PIER (one the player built, pier.gd, or the old generated boardwalk of the fixed start) the ship docks at its end with the gangplank: the letter is delivered at
# once, settlers walk down the gangplank in full batches, colonists walk up it. With NO PIER the ship lies at ANCHOR offshore near the landing point (the anchorage, worked out from the landing site)
# and a ROWBOAT (rowboat.gd) carries the letter, the supplies, ONE settler at most and whoever leaves between the ship and the beach: the letter and the settler come ashore when the boat touches the
# beach (BOAT_ROW_SECONDS after the ship anchors), the boat waits there, and goes back before the ship sails. The offer of the letter is capped at BOAT_BATCH_LIMIT and the letter says why. The
# timing (every ship_interval_days, the stay, the slides) is the same either way. A pier finished between visits changes the NEXT visit (a ship already at anchor stays at anchor); taking it
# down sends the ships back to anchor. THE PLAYER'S OWN SHIP (voyage.gd) is another vessel: it is only moved by the player. The scheduled ship anchors away from where it lies (the anchorage is
# worked out again at each arrival) and, with a pier, waits outside while the player's ship is in the berth. The START of a game (a landing the player chose): the player sailed his own ship and rowed
# ashore; the friend steps ashore beside him (_friend_steps_ashore) and the clock and this schedule start with the real world.
#
# Everything is timed from the game clock's absolute time (total_seconds), so the sleep time-skip, fast forward and pausing can never make it inconsistent: a ship that
# docks while the player sleeps is docked when he wakes with its letter waiting, and what is left of its stay is simply what the clock says (never longer than a day).
# Dying and leaving are different ways out: board() takes a colonist off the books for good (Colony.remove_colonist), dying goes through Colony.colonist_died.

signal ship_arriving
signal ship_docked(letter: Dictionary)
signal ship_departing
signal ship_gone
signal letter_added(letter: Dictionary)
signal settlers_arrived(count: int)
signal colonist_boarded(colonist_name: String)
signal reply_sent(count: int)

enum State { AWAY, ARRIVING, DOCKED, DEPARTING }
enum Mode { PIER, OFFSHORE }

# The rowboat's way between the ship and the beach (clock seconds, each way), how many settlers it carries, how far off the beach the ship anchors (cells).
const BOAT_ROW_SECONDS: float = 8.0
const BOAT_BATCH_LIMIT: int = 1
const ANCHOR_CELLS: int = 6

@export_group("Timing")
@export var ship_interval_days: int = 6
@export var first_ship_day: int = 3
# The time of day the ship comes in (0 = dawn), and how long the sliding in and out take (clock seconds: a game day is day_length of them).
@export var arrival_time_of_day: float = 0.12
@export var slide_clock_seconds: float = 40.0
# How long it lies docked (game days).
@export var dock_days: float = 1.0
@export_group("Offers")
# The offer of the first letter, and the offer formula for the others: offer_max - (colonists - 1) / offer_colonists_per_step, kept between offer_min and offer_max
# (1 to 3 colonists: 4, 4 to 6: 3, 7 to 9: 2, 10 or more: 1).
@export var first_offer: int = 2
@export var offer_max: int = 4
@export var offer_min: int = 1
@export var offer_colonists_per_step: int = 3
# How long between one settler stepping off the ship and the next (seconds).
@export var settler_gap_seconds: float = 1.6
# The ship waits this long (real seconds) for the gangplank to empty before anybody still on it is put back on the boardwalk.
@export var gangplank_clear_seconds: float = 20.0
# The letters kept for the 'Letters' button (the current one and the last 5).
@export var letters_kept: int = 6
@export var rng_seed: int = 0
@export_group("Supplies")
# Every ship brings supplies: this many iron ingots (a letter entry in data/letters.json may say its own, and spare tools), in a crate on the landing. The letter mentions them.
@export var supply_ingots_min: int = 1
@export var supply_ingots_max: int = 3
# Clay in the supply crate: supply_clay_min .. supply_clay_max lumps per ship (0 to 2), drawn from a generator of its own (the ship's main one is not touched, so the letters and the
# settlers come out as before).
@export var supply_clay_min: int = 0
@export var supply_clay_max: int = 2

const LETTERS_PATH: String = "res://data/letters.json"
const LAND_Y_OFFSET: float = 0.0

var state: State = State.AWAY
var ship: Ship = null
var landing: ShipLanding = null
# The gangplank over the gap between the boardwalk and the ship: laid while docked, pulled in before the ship leaves (the ship waits until nobody is on it).
var gangplank: Gangplank = null
# The way the ship arrives now (or will, when it is away): at the pier, or at anchor with the rowboat. The rowboat, the anchorage, and the state of an anchored visit.
var mode: Mode = Mode.PIER
var rowboat: Rowboat = null
var anchorage: Dictionary = {}
var pier_node: Node2D = null
var visit_ready: bool = true
var boat_ashore: bool = false
var offshore_visits: int = 0
var pier_hint_said: bool = false
var _pending_plan: Dictionary = {}
var _posts: Array[Node] = []
var _berth_hint_said: bool = false
# The line the friend said when he stepped ashore beside the player (a landing the player chose).
var friend_line: String = ""
var _last_now: float = -1.0
var _gang_wait: float = 0.0
var colony: Node = null
var rng := RandomNumberGenerator.new()

# The clock-second the next ship arrives at, and the times of the ship now here.
var next_arrival: float = 0.0
var arrived_at: float = 0.0
var ships_arrived: int = 0
# What was agreed on the last reply: how many settlers (and which) the NEXT ship brings; whether the last reply was sent at all.
var agreed: int = 0
var agreed_people: Array = []
var last_reply_sent: bool = true
# The current offer (what the letter of the ship now here, or the last one, says), who they would be, and the reply being written.
var offer: int = 0
var offer_people: Array = []
var reply: int = 0
var reply_is_sent: bool = false
var letters: Array = []
# The settlers still to step off the ship (background ids), and their timer.
var _to_land: Array = []
var _land_timer: float = 0.0
var passengers_total: int = 0
var settlers_total: int = 0
# A letter that came while the player slept (or while another panel was up) and has not been shown yet.
var letter_waiting: bool = false
var _text: Dictionary = {}
# What the last ship brought: {"ingots": n, "tools": [{"kind", "percent"}]}; where it went: the crate on the landing (null when it could not be placed), and a line saying so.
var supplies_last: Dictionary = {}
var supply_crate: Node2D = null
var supplies_note: String = ""
var supplies_total: int = 0
var supplies_clay_total: int = 0


func _ready() -> void:
	add_to_group("ship_manager")
	if rng_seed != 0:
		rng.seed = rng_seed
	else:
		rng.randomize()
	_text = JSON.parse_string(FileAccess.get_file_as_string(LETTERS_PATH))
	if not (_text is Dictionary):
		_text = {}
	# (the GameClock is set up after the Colony: the first arrival is worked out on the first frame)

var _initialised: bool = false
var _world: Node = null
var _landing_point: Vector2 = Vector2.ZERO

# --- Setup: the landing and the ship go into the world (Colony calls this once) ----------------------------------------------------

func setup(owner_colony: Node, world: Node, landing_point: Vector2) -> void:
	colony = owner_colony
	_world = world
	_landing_point = landing_point
	# (the world is still setting up its children: the landing and the ship go in a moment later)
	_build_world.call_deferred()

# The actors go in (the landing marker, the ship, the markers, the rowboat); then they are set to the way ships come: to the PIER (WaterMap.dock_plan: the old generated boardwalk of the fixed start, or a
# pier that stood from the start) or, with none, to ANCHOR offshore near the landing point (the player's own ship and rowboat, voyage.gd, are separate vessels).
func _build_world() -> void:
	landing = ShipLanding.new()
	landing.name = "ShipLanding"
	_world.add_child(landing)
	ship = Ship.new()
	ship.name = "Ship"
	_world.add_child(ship)
	_dock_marker = Marker2D.new()
	_dock_marker.name = "ShipDock"
	_world.add_child(_dock_marker)
	_boarding_marker = Marker2D.new()
	_boarding_marker.name = "BoardingPoint"
	_world.add_child(_boarding_marker)
	rowboat = Rowboat.new()
	_world.add_child(rowboat)
	var plan: Dictionary = WaterMap.dock_plan
	if not plan.is_empty() and bool(plan.get("ok", false)):
		mode = Mode.PIER
		_use_pier_plan(plan, false)
	else:
		mode = Mode.OFFSHORE
		_use_anchorage()
		# (a pier that was placed before the world was built (a test, the bug-bash) is taken in now)
		if pier_node != null and is_instance_valid(pier_node) and pier_node.state == pier_node.State.BUILT:
			on_pier_built(pier_node)
		elif _world.get("restoring") != true and _world.get("vessel_state") is Dictionary and not (_world.get("vessel_state") as Dictionary).is_empty() and colony != null:
			# (a landing the player chose: the friend is held out of the world until he steps ashore beside the player, a moment later)
			colony.hold_friend = true
			_friend_steps_ashore.call_deferred()
	ship.slide = 0.0

var _dock_marker: Marker2D = null
var _boarding_marker: Marker2D = null

# --- The two ways to lie ------------------------------------------------------------------------------------------------------------

# Set up for a pier: the landing marker at the foot of the gangplank, the gangplank (made the first time), the ship's way to the berth, the posts. `player_pier`: the posts of a one-cell pier.
func _use_pier_plan(plan: Dictionary, player_pier: bool) -> void:
	landing.board_pos = plan["board_point"]
	landing.position = plan["board_point"]
	landing.land_pos = plan["land_point"]
	if gangplank == null or not is_instance_valid(gangplank):
		gangplank = Gangplank.new()
		gangplank.setup(plan)
		_world.add_child(gangplank)
	else:
		gangplank.setup(plan)
	_apply_dock(plan)
	_free_posts()
	if player_pier:
		_add_pier_posts(plan)
	else:
		_add_posts(plan)

# Set up for anchoring: the ship's way to its anchorage, the landing marker on the beach (people board and step ashore there), the rowboat's way; no gangplank, no posts.
func _use_anchorage() -> void:
	if anchorage.is_empty():
		anchorage = _compute_anchorage()
	if anchorage.is_empty():
		# (nowhere clear of the player's ship: the old rule, he is not in the way of a visit that is only drawn)
		anchorage = _compute_anchorage(false)
	if anchorage.is_empty():
		push_warning("ShipManager: no anchorage near the landing point and no pier: no ship will come")
		return
	landing.board_pos = anchorage["board"]
	landing.position = anchorage["board"]
	landing.land_pos = anchorage["land"]
	if gangplank != null and is_instance_valid(gangplank):
		gangplank.queue_free()
	gangplank = null
	_free_posts()
	ship.set_dock(anchorage["route"], anchorage["origin"], 0.0, bool(anchorage["east"]))
	_dock_marker.position = anchorage["origin"]
	_boarding_marker.position = anchorage["board"]
	rowboat.set_route(anchorage["from"], anchorage["to"])

# Where the ship anchors: a hull-sized patch of open sea (DockPlanner.hull_ok) about ANCHOR_CELLS cells off the landing site's beach, in the direction of the sea, with an ocean route out to the
# edge of the map and a straight run for the rowboat to the beach. {} when there is no landing site (the old fixed start) or no such place.
func _compute_anchorage(avoid_player_ship: bool = true) -> Dictionary:
	var site: Dictionary = WaterMap.landing_site
	if site.is_empty():
		return {}
	var shore: Vector2i = site["cell"]
	var sea: Vector2i = site["sea"]
	var shore_c: Vector2 = (Vector2(shore) + Vector2(0.5, 0.5)) * 32.0
	var beach_water: Vector2 = shore_c + Vector2(sea) * 24.0
	var target: Vector2 = shore_c + Vector2(sea) * float(ANCHOR_CELLS) * 32.0
	var base := Vector2i(floori(target.x / 32.0), roundi(target.y / 32.0) - 1)
	var best_d: float = INF
	var best: Dictionary = {}
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			var c: Vector2i = base + Vector2i(dx, dy)
			var centre: Vector2 = DockPlanner._hull_centre(c)
			var d: float = centre.distance_to(target)
			if d >= best_d or not DockPlanner.hull_ok(c) or not _boat_line_ok(centre, beach_water):
				continue
			# (not on top of the player's own ship)
			if avoid_player_ship and Voyage.instance != null and is_instance_valid(Voyage.instance.ship) and Voyage.instance.ship.pos.distance_to(centre) < 6.0 * 32.0:
				continue
			var path: Array[Vector2i] = DockPlanner._ocean_route(c)
			if path.is_empty():
				continue
			var points := PackedVector2Array()
			for cell in path:
				points.append(DockPlanner._hull_centre(cell))
			points = DockPlanner._pull_straight(points)
			best_d = d
			var origin: Vector2 = centre + Vector2(0.0, 20.0)
			best = {"slot": c, "centre": centre, "route": points, "origin": origin, "east": DockPlanner.route_faces_east(points),
				"board": shore_c + Vector2(sea) * 4.0, "land": WaterMap.landing_point(shore_c), "from": origin + Vector2(0.0, 2.0), "to": beach_water}
	# (the boat's beach is a little way along the shore from the player's beached rowboat)
	if not best.is_empty() and Voyage.instance != null and is_instance_valid(Voyage.instance.boat) and Voyage.instance.boat_state == Voyage.Boat.BEACHED:
		var tangent: Vector2 = Vector2(LandingSites.tangent(sea))
		if (best["to"] as Vector2).distance_to(Voyage.instance.boat.pos) < 48.0:
			best["to"] = (best["to"] as Vector2) + tangent * 56.0
	return best

# Is the straight way for the boat from the ship to the beach all sea (but its last few pixels, on the sand)?
func _boat_line_ok(a: Vector2, b: Vector2) -> bool:
	var length: float = a.distance_to(b)
	var steps: int = maxi(1, int(ceil(length / 8.0)))
	for k in steps:
		if not WaterMap.is_ocean(WaterMap.tile_of(a.lerp(b, float(k) / float(steps)))):
			return false
	return true

func _free_posts() -> void:
	for p in _posts:
		if is_instance_valid(p):
			p.queue_free()
	_posts.clear()

# Mooring posts of a PLAYER pier (one cell wide): two at the tip's corners that face the land and two flanking the root.
func _add_pier_posts(plan: Dictionary) -> void:
	var land: Vector2i = plan["land_cell"]
	var dir: int = int(plan["dir"])
	var tip: Vector2i = plan["tip_cell"]
	var tile: float = 32.0
	var head_y: float = (float(tip.y) + (1.0 if dir < 0 else 0.0)) * tile - (5.0 if dir < 0 else -5.0)
	var root_y: float = (float(land.y) + (0.0 if dir < 0 else 1.0)) * tile + (-3.0 if dir < 0 else 3.0)
	var spots: Array[Vector2] = [
		Vector2(float(tip.x) * tile + 4.0, head_y), Vector2(float(tip.x) * tile + tile - 4.0, head_y),
		Vector2(float(land.x) * tile + 4.0, root_y), Vector2(float(land.x) * tile + tile - 4.0, root_y),
	]
	var n: int = 0
	for at in spots:
		var post := PierPost.new()
		n += 1
		post.name = "PierPost%d" % n
		post.position = at
		_world.add_child(post)
		_posts.append(post)

# --- The player's pier: ships dock at it once it stands; without it they anchor ---------------------------------------------------------

func on_pier_built(pier: Node2D) -> void:
	pier_node = pier
	if ship == null or not is_instance_valid(ship):
		return
	var anchor: Variant = _world.get("hull_anchor")
	var dock: Dictionary = DockPlanner.dock_data(anchor if anchor != null else Vector2(62.0, 84.0))
	var plan: Dictionary = DockPlanner.replan(pier.pier_shore, pier.pier_dir, pier.pier_length, dock)
	var hud: Node = get_tree().get_first_node_in_group("hud")
	if not bool(plan.get("ok", false)):
		push_warning("ShipManager: the pier cannot take a ship (no berth off its end)")
		if hud != null:
			hud.say("No ship could lie off this pier.")
		return
	var boarding_offset: Variant = _world.get("boarding_offset")
	plan["board_point"] = plan["board_point"] + (boarding_offset if boarding_offset != null else Vector2.ZERO)
	var dock_offset: Variant = _world.get("ship_dock_offset")
	plan["ship_offset"] = dock_offset if dock_offset != null else Vector2.ZERO
	if state == State.AWAY:
		_switch_to_pier(plan)
	else:
		# (a ship is here at anchor now: the next one docks)
		_pending_plan = plan
	if hud != null:
		hud.say("The pier is finished: ships can dock there now.")

func _switch_to_pier(plan: Dictionary) -> void:
	WaterMap.dock_plan = plan
	WaterMap.set_gangplank_cells(plan["gangplank_cells"])
	mode = Mode.PIER
	_use_pier_plan(plan, true)

func on_pier_removed(pier: Node2D) -> void:
	if pier_node == pier:
		pier_node = null
	_pending_plan = {}
	if ship == null or not is_instance_valid(ship) or landing == null or not is_instance_valid(landing):
		return
	WaterMap.set_gangplank(false)
	WaterMap.dock_plan = {}
	WaterMap.set_gangplank_cells([] as Array[Vector2i])
	mode = Mode.OFFSHORE
	_use_anchorage()
	if state != State.AWAY:
		# (a ship was at the pier when it went: it is at anchor now, and the boat is ashore)
		visit_ready = true
		boat_ashore = true

# --- The rowboat, and the friend ashore ------------------------------------------------------------------------------------------------------

# Where the rowboat is, from the clock: out from the ship (BOAT_ROW_SECONDS), at the beach, back to the ship before the ship sails; aboard (out of sight) otherwise.
func _boat_progress(now: float, base_dock_len: float) -> void:
	if rowboat == null or mode != Mode.OFFSHORE:
		if rowboat != null and mode != Mode.OFFSHORE:
			rowboat.set_progress(0.0, false)
		return
	if state != State.DOCKED:
		rowboat.set_progress(0.0, false)
		boat_ashore = false
		return
	var bt: float = now - arrived_at - slide_clock_seconds
	if bt < BOAT_ROW_SECONDS:
		rowboat.set_progress(bt / BOAT_ROW_SECONDS, bt > 0.0, false)
		boat_ashore = false
	elif bt < base_dock_len:
		rowboat.set_progress(1.0, true, false)
		boat_ashore = visit_ready
	else:
		var back: float = 1.0 - (bt - base_dock_len) / BOAT_ROW_SECONDS
		rowboat.set_progress(back, back > 0.0, true)
		boat_ashore = false

# A landing the player chose: the friend steps ashore beside the player (the rowboat's other passenger), with a short line.
func _friend_steps_ashore() -> void:
	if colony == null:
		return
	var player: Node2D = _world.get_node_or_null("MainCharacter") as Node2D
	var target: Vector2 = Vector2.INF
	if player != null:
		var GroundPlacement = load("res://scripts/ground_placement.gd")
		var want: Vector2 = player.position + Vector2(-22.0, 4.0)
		var spot: Vector2 = GroundPlacement.find_free_ground_near(get_tree(), want, Vector2(14, 10), GroundPlacement.MAP, 64.0)
		target = spot if spot != Vector2.INF else want
		colony.friend_start = target
		# he steps out of the rowboat at the beach where the player did and walks up beside him
		var state: Variant = _world.get("vessel_state")
		if state is Dictionary and (state as Dictionary).has("shore"):
			var shore_c: Vector2 = (Vector2(state["shore"]) + Vector2(0.5, 0.5)) * 32.0
			var from: Vector2 = GroundPlacement.find_free_ground_near(get_tree(), shore_c + (shore_c - player.position).normalized() * 6.0, Vector2(14, 10), GroundPlacement.MAP, 48.0)
			if from != Vector2.INF:
				colony.friend_start = from
	colony.hold_friend = false
	colony.land_held_friend()
	var hud: Node = get_tree().get_first_node_in_group("hud")
	if not colony.colonists.is_empty() and target != Vector2.INF and colony.friend_start.distance_to(target) > 4.0:
		colony.colonists[0].walk_off_ship(target)
	if not colony.colonists.is_empty():
		friend_line = "%s steps ashore: \"Solid ground at last. Where shall we begin?\"" % String(colony.colonists[0].display_name)
		# (the first foot on the spare land: the friend is Frightened for a day)
		if colony.colonists[0].fear.start():
			friend_line = "%s steps ashore, too frightened to work today. Give them a day." % String(colony.colonists[0].display_name)
		if hud != null:
			hud.say(friend_line)

# The ship goes where the plan docks it (DockPlanner: computed from the gangplank's length and the hull anchor); the markers that show where things are in the running scene's tree
# (the ship's resting place, the deck point where people step between the gangplank and the ship) follow.
func _apply_dock(plan: Dictionary) -> void:
	var offset: Vector2 = plan.get("ship_offset", Vector2.ZERO)
	var route: PackedVector2Array = plan["route"]
	if offset != Vector2.ZERO and route.size() > 0:
		route[route.size() - 1] += offset
	ship.set_dock(route, Vector2(plan["ship_origin"]) + offset, float(plan["sort_lift"]), bool(plan["facing_east"]))
	_dock_marker.position = Vector2(plan["ship_origin"]) + offset
	_boarding_marker.position = plan["board_point"]

# HULL_ANCHOR changed (the export, or a test): the dock is worked out again for the same place on the coast; the ship, the gangplank, the landing and the markers follow. Only while the
# plank is pulled in (nobody can be on it). False when it could not be done.
func set_hull_anchor(anchor: Vector2) -> bool:
	if ship == null or gangplank == null or (gangplank != null and gangplank.walkable):
		return false
	var old: Dictionary = WaterMap.dock_plan
	var land: Vector2i = old["land_cell"]
	var tip: Vector2i = old["tip_cell"]
	var plan: Dictionary = DockPlanner.replan(land, int(old["dir"]), absi(tip.y - land.y), DockPlanner.dock_data(anchor))
	if not bool(plan.get("ok", false)):
		return false
	var boarding_offset: Vector2 = _world.get("boarding_offset") if _world.get("boarding_offset") != null else Vector2.ZERO
	plan["board_point"] = plan["board_point"] + boarding_offset
	plan["ship_offset"] = _world.get("ship_dock_offset") if _world.get("ship_dock_offset") != null else Vector2.ZERO
	WaterMap.dock_plan = plan
	WaterMap.set_gangplank_cells(plan["gangplank_cells"])
	gangplank.setup(plan)
	landing.board_pos = plan["board_point"]
	landing.position = plan["board_point"]
	landing.land_pos = plan["land_point"]
	_apply_dock(plan)
	return true

# Mooring posts (things that stand up: they y-sort with the people by their foot): two at the outer corners of the boardwalk's head and two flanking the stem where it leaves the land.
func _add_posts(plan: Dictionary) -> void:
	var land: Vector2i = plan["land_cell"]
	var dir: int = int(plan["dir"])
	var tip: Vector2i = plan["tip_cell"]
	var tile: float = 32.0
	var head_y: float = (float(tip.y) + (1.0 if dir < 0 else 0.0)) * tile - (5.0 if dir < 0 else -5.0)   # the head's edge that faces the land
	var stem_x: float = float(land.x) * tile
	var spots: Array[Vector2] = [
		Vector2((float(tip.x) - 1.0) * tile + 4.0, head_y), Vector2((float(tip.x) + 2.0) * tile - 4.0, head_y),
		Vector2(stem_x + 4.0, (float(land.y) + (0.0 if dir < 0 else 1.0)) * tile + (-3.0 if dir < 0 else 3.0)),
		Vector2(stem_x + tile - 4.0, (float(land.y) + (0.0 if dir < 0 else 1.0)) * tile + (-3.0 if dir < 0 else 3.0)),
	]
	var n: int = 0
	for at in spots:
		var post := PierPost.new()
		n += 1
		post.name = "PierPost%d" % n
		post.position = at
		_world.add_child(post)
		_posts.append(post)

func _clock() -> Node:
	return get_tree().get_first_node_in_group("game_clock")

func _seconds_of_day(d: int, clock: Node, tod: float = -1.0) -> float:
	var t: float = arrival_time_of_day if tod < 0.0 else tod
	return (float(d - 1) + t) * clock.day_length

func _now() -> float:
	var clock: Node = _clock()
	return clock.total_seconds() if clock != null else 0.0

func _day_length() -> float:
	var clock: Node = _clock()
	return clock.day_length if clock != null else 600.0

# --- Queries -----------------------------------------------------------------------------------------------------------------------

# Fully alongside: the letter is here, settlers land, colonists may board and the reply may still be written.
func is_docked() -> bool:
	return state == State.DOCKED and (mode == Mode.PIER or boat_ashore)

# Heavy goods (a later feature: crates of tools and machinery) can only come where a ship docks: never by the rowboat.
func heavy_goods_possible() -> bool:
	return mode == Mode.PIER

# A ship is at the pier now (it cannot be taken down).
func pier_in_use() -> bool:
	return mode == Mode.PIER and state != State.AWAY and pier_node != null and is_instance_valid(pier_node)

func board_point() -> Vector2:
	return landing.board_point() if landing != null else Vector2.ZERO

# The dry ground behind the quay that settlers walk on to.
func land_point() -> Vector2:
	return landing.land_point() if landing != null else Vector2.ZERO

# The offer for a colony of this many colonists (see the exports).
func offer_for(colonists: int) -> int:
	return clampi(offer_max - maxi(0, colonists - 1) / maxi(1, offer_colonists_per_step), offer_min, offer_max)

func living_count() -> int:
	return colony.colonists.size() if colony != null else 1

func days_until_arrival() -> int:
	return maxi(0, int(ceil((next_arrival - _now()) / _day_length())))

# The hint under the clock.
func hint_text() -> String:
	var offshore: bool = mode == Mode.OFFSHORE
	match state:
		State.ARRIVING:
			return "Ship arriving: no pier, it will anchor offshore" if offshore else "Ship arriving"
		State.DOCKED:
			if offshore and not visit_ready:
				return "Ship at anchor: the rowboat is coming (no pier)"
			if reply_is_sent:
				return ("Ship at anchor: reply sent (%d)" if offshore else "Ship docked: reply sent (%d)") % reply
			return "Reply before the rowboat leaves" if offshore else "Reply before the ship sails"
		State.DEPARTING:
			return "Ship sailing"
	var d: int = days_until_arrival()
	var text: String = "Ship in %d day%s" % [d, "" if d == 1 else "s"] if d > 0 else "Ship today"
	if offshore and WaterMap.dock_plan.is_empty():
		text += " (no pier: rowboat only)"
	if letters.size() > 0 and agreed > 0:
		text += " (bringing %d)" % agreed
	return text

func current_letter() -> Dictionary:
	return letters[letters.size() - 1] if not letters.is_empty() else {}

# Whether the reply can still be changed: only while the ship is docked and nothing has been sent.
func can_reply() -> bool:
	return state == State.DOCKED and visit_ready and not reply_is_sent and offer > 0 and (mode == Mode.PIER or boat_ashore)

# --- The reply ---------------------------------------------------------------------------------------------------------------------

func set_reply(n: int) -> void:
	if not can_reply():
		return
	reply = clampi(n, 0, offer)

func send_reply() -> bool:
	if not can_reply():
		return false
	reply_is_sent = true
	var l: Dictionary = current_letter()
	if not l.is_empty():
		l["reply"] = reply
		l["sent"] = true
	reply_sent.emit(reply)
	var hud: Node = get_tree().get_first_node_in_group("hud")
	if hud != null:
		hud.say("Reply sent: %d" % reply)
	return true

# --- The clock drives everything ----------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	var clock: Node = _clock()
	if clock == null or ship == null:
		return
	if not _initialised:
		_initialised = true
		if ships_arrived == 0 and state == State.AWAY and next_arrival <= 0.0:
			next_arrival = _seconds_of_day(first_ship_day, clock)
	var now: float = clock.total_seconds()
	var dl: float = clock.day_length
	var base_dock_len: float = dl * dock_days
	# (an anchored visit lasts as long as a docked one, and the rowboat's last trip back to the ship takes BOAT_ROW_SECONDS more)
	var dock_len: float = base_dock_len + (BOAT_ROW_SECONDS if mode == Mode.OFFSHORE else 0.0)
	_gangplank_step(now, delta)
	match state:
		State.AWAY:
			if now >= next_arrival:
				if _berth_blocked():
					if not _berth_hint_said:
						_berth_hint_said = true
						var hud: Node = get_tree().get_first_node_in_group("hud")
						if hud != null:
							hud.say("Your ship is in the berth: the supply ship waits outside.")
				else:
					_berth_hint_said = false
					_arrive(next_arrival)
		State.ARRIVING:
			pass
		State.DOCKED:
			pass
		State.DEPARTING:
			pass
	# (a state change above may have moved on: the phase is worked out from the times, so a long jump of the clock lands in the right one)
	if state != State.AWAY:
		var t: float = now - arrived_at
		if state == State.ARRIVING and t >= slide_clock_seconds:
			_dock()
		if state == State.DOCKED and mode == Mode.OFFSHORE and not visit_ready and t - slide_clock_seconds >= BOAT_ROW_SECONDS:
			_boat_arrives()
		if state == State.DOCKED and t >= slide_clock_seconds + dock_len:
			_depart()
		if state == State.DEPARTING and t >= slide_clock_seconds * 2.0 + dock_len:
			_gone()
	_place(now, base_dock_len, dock_len)
	_tick_landing(delta)

# The ship's place on its slide, and the rowboat's.
func _place(now: float, base_dock_len: float, dock_len: float) -> void:
	if state == State.ARRIVING:
		ship.slide = (now - arrived_at) / slide_clock_seconds
	elif state == State.DOCKED:
		ship.slide = 1.0
	elif state == State.DEPARTING:
		ship.slide = 1.0 - (now - arrived_at - slide_clock_seconds - dock_len) / slide_clock_seconds
	else:
		ship.slide = 0.0
	_boat_progress(now, base_dock_len)

# Only the places, with nothing of the schedule done (a loaded game: save_system.gd).
func place_by_clock() -> void:
	if ship == null:
		return
	var base: float = _day_length() * dock_days
	_place(_now(), base, base + (BOAT_ROW_SECONDS if mode == Mode.OFFSHORE else 0.0))

# The player's own ship lies in the pier's berth: the scheduled ship cannot dock (it waits until the berth is free).
func _berth_blocked() -> bool:
	var plan: Dictionary = WaterMap.dock_plan
	return Voyage.instance != null and Voyage.instance.blocks_berth() and not plan.is_empty() and bool(plan.get("ok", false))

func _arrive(at: float) -> void:
	# the way it comes this time: to the pier when there is one that can take a ship, else to anchor
	var plan: Dictionary = WaterMap.dock_plan
	if not plan.is_empty() and bool(plan.get("ok", false)):
		if mode != Mode.PIER or gangplank == null:
			mode = Mode.PIER
			_use_pier_plan(plan, pier_node != null)
	else:
		if mode != Mode.OFFSHORE or anchorage.is_empty():
			mode = Mode.OFFSHORE
			_use_anchorage()
		elif Voyage.instance != null:
			# (the player's ship may lie where it anchored last time: the anchorage is worked out again)
			anchorage = {}
			_use_anchorage()
	if mode == Mode.OFFSHORE:
		visit_ready = false
		boat_ashore = false
		offer = 0
		offshore_visits += 1
		if not pier_hint_said:
			pier_hint_said = true
			var hud: Node = get_tree().get_first_node_in_group("hud")
			if hud != null:
				hud.say("The captain cannot dock without a pier. Build one from the Harbour tab (B) and ships can dock and bring more people.")
	else:
		visit_ready = true
	state = State.ARRIVING
	arrived_at = at
	ships_arrived += 1
	ship_arriving.emit()
	AudioManager.play_ui("ship_horn")

func _dock() -> void:
	state = State.DOCKED
	if mode == Mode.OFFSHORE:
		# (at anchor: the letter, the supplies and the settler come ashore with the rowboat: _boat_arrives)
		return
	visit_ready = true
	_deliver_letter()
	_drop_supplies(supplies_last)
	_to_land = agreed_people.duplicate()
	_land_timer = 0.0
	ship_docked.emit(current_letter())
	letter_waiting = true
	AudioManager.play_ui("letter_chime")

# The rowboat touches the beach: the letter is read, the supplies are put on the beach, the one settler (BOAT_BATCH_LIMIT) steps out.
func _boat_arrives() -> void:
	visit_ready = true
	boat_ashore = true
	_deliver_letter()
	_drop_supplies(supplies_last)
	# (the rowboat brings nobody until a free house exists)
	_to_land = agreed_people.slice(0, BOAT_BATCH_LIMIT) if colony != null and colony.free_houses() > 0 else []
	_land_timer = 0.0
	ship_docked.emit(current_letter())
	letter_waiting = true
	AudioManager.play_ui("letter_chime")

func _depart() -> void:
	# The reply sails with the ship: what was sent (0 when nothing was) is what the NEXT ship brings.
	state = State.DEPARTING
	var l: Dictionary = current_letter()
	if reply_is_sent:
		agreed = reply
		agreed_people = offer_people.slice(0, reply)
		last_reply_sent = true
	else:
		agreed = 0
		agreed_people = []
		last_reply_sent = false
		if not l.is_empty():
			l["reply"] = 0
			l["sent"] = false
	# (whoever has not come ashore yet from the ship's side when it sails is landed at once: nobody is lost with it)
	_land_all_now()
	ship_departing.emit()
	letter_waiting = false

func _gone() -> void:
	state = State.AWAY
	next_arrival = arrived_at + float(ship_interval_days) * _day_length()
	# (a long clock jump can overshoot more than one arrival: the next one is always in the future)
	while next_arrival <= _now() and ship_interval_days > 0:
		next_arrival += float(ship_interval_days) * _day_length()
	reply_is_sent = false
	boat_ashore = false
	# (a pier finished while the ship lay at anchor takes the next one)
	if not _pending_plan.is_empty():
		_switch_to_pier(_pending_plan)
		_pending_plan = {}
	ship_gone.emit()

# --- The letter --------------------------------------------------------------------------------------------------------------------

func _deliver_letter() -> void:
	var clock: Node = _clock()
	var n: int = living_count()
	var first: bool = ships_arrived == 1
	offer = first_offer if first else offer_for(n)
	if mode == Mode.OFFSHORE:
		# (the rowboat takes one passenger at most)
		offer = mini(offer, BOAT_BATCH_LIMIT)
	offer_people = []
	for i in offer:
		offer_people.append(SettlerData.random_background(rng))
	reply = 0
	reply_is_sent = false
	var kind: String = "first" if first else ("regular" if last_reply_sent else "noreply")
	var pool: Array = _text.get(kind, ["{people}"])
	var entry = pool[(ships_arrived - 1) % pool.size()]
	# (an entry is a plain text, or {"text": ..., "supplies": {"ingots": n, "tools": [{"kind": "axe", "percent": 10}]}} for a letter that brings something of its own)
	var template: String = String(entry["text"]) if entry is Dictionary else String(entry)
	supplies_last = _pick_supplies(entry["supplies"] if entry is Dictionary and entry.has("supplies") else {})
	var senders: Array = _text.get("senders", ["The Harbour Office"])
	var sender: String = String(senders[rng.randi_range(0, senders.size() - 1)])
	var arrived_text: String
	if first:
		arrived_text = ""
	elif agreed_people.is_empty():
		arrived_text = String(_text.get("arrived_none", "Nobody came on this ship."))
	else:
		arrived_text = String(_text.get("arrived_some", "On this ship came {who}.")).replace("{who}", SettlerData.people_text(agreed_people))
		# (only when somebody does come ashore: at anchor with no free house nobody does)
		if not ColonistFear.disabled() and (mode != Mode.OFFSHORE or (colony != null and colony.free_houses() > 0)):
			arrived_text += " " + String(_text.get("afraid_line", "They are afraid to step onto this land. Give them a day."))
	var supplies_line: String = supplies_text(supplies_last)
	if not template.contains("{supplies}") and supplies_line != "":
		# (a letter without the {supplies} place gets the sentence before its sign-off, else at the end)
		var sign_off: String = "\n\nYours"
		template = template.replace(sign_off, "\n\n{supplies}" + sign_off) if template.contains(sign_off) else template + "\n\n{supplies}"
	var offshore_line: String = ""
	if mode == Mode.OFFSHORE:
		offshore_line = String(_text.get("offshore_line", "The captain cannot dock without a pier, so only a rowboat comes ashore: it carries one passenger at most and nothing heavy. A pier would let the ship dock and bring more."))
		# (with no free house nobody can come ashore: the letter says so)
		if colony != null and colony.free_houses() <= 0:
			offshore_line += " " + String(_text.get("no_house_line", "There is no free house for anyone to live in, so nobody will come ashore this time: build a house."))
		var sign_off2: String = "\n\nYours"
		template = template.replace(sign_off2, "\n\n{offshore}" + sign_off2) if template.contains(sign_off2) else template + "\n\n{offshore}"
	var body: String = template.replace("{offshore}", offshore_line).replace("{supplies}", supplies_line).replace("{offer}", _number_word(offer)).replace("{people}", SettlerData.people_text(offer_people)).replace("{arrived}", arrived_text).replace("{sender}", sender).replace("{day}", str(clock.day))
	body = body.replace("  ", " ")
	var letter: Dictionary = {
		"id": ships_arrived, "day": clock.day, "sender": sender, "body": body, "offer": offer, "people": offer_people.duplicate(),
		"reply": -1, "sent": false, "arrived": agreed_people.size(), "no_reply": not last_reply_sent,
		"supplies": supplies_last.duplicate(true), "offshore": mode == Mode.OFFSHORE,
	}
	letters.append(letter)
	while letters.size() > letters_kept:
		letters.remove_at(0)
	letter_added.emit(letter)

# --- Supplies: iron (and perhaps spare tools) in a crate on the landing ----------------------------------------------------------------------------------

func _pick_supplies(given: Dictionary) -> Dictionary:
	var ingots: int = int(given["ingots"]) if given.has("ingots") else rng.randi_range(mini(supply_ingots_min, supply_ingots_max), maxi(supply_ingots_min, supply_ingots_max))
	var tools: Array = []
	for t in given.get("tools", []):
		tools.append({"kind": String(t.get("kind", "axe")), "percent": int(t.get("percent", 10))})
	var clay: int = 0
	if given.has("clay"):
		clay = int(given["clay"])
	else:
		var clay_rng := RandomNumberGenerator.new()
		clay_rng.seed = int(ships_arrived) * 7919 + 13
		clay = clay_rng.randi_range(mini(supply_clay_min, supply_clay_max), maxi(supply_clay_min, supply_clay_max))
	return {"ingots": maxi(0, ingots), "tools": tools, "clay": maxi(0, clay)}

# "two ingots of iron and a worn-out spare axe" in a sentence ("" for nothing).
func supplies_text(s: Dictionary) -> String:
	var parts: Array[String] = []
	var n: int = int(s.get("ingots", 0))
	if n > 0:
		parts.append("%s of iron" % ("one ingot" if n == 1 else "%s ingots" % _number_word(n)))
	for t in s.get("tools", []):
		parts.append("a worn spare %s" % String(t["kind"]).replace("_", " "))
	var clay_n: int = int(s.get("clay", 0))
	if clay_n > 0:
		parts.append("%s of clay" % ("a lump" if clay_n == 1 else "%s lumps" % _number_word(clay_n)))
	if parts.is_empty():
		return ""
	var what: String = " and ".join(parts)
	return String(_text.get("supplies_line", "We send {what}.")).replace("{what}", what)

# The supplies go into a crate on the landing (on dry ground beside the steps); a spare tool goes into a toolbox with room, else lies beside the crate. If nowhere can be found it
# is said in supplies_note (and printed), never silently dropped.
func _drop_supplies(s: Dictionary) -> void:
	supplies_note = ""
	supply_crate = null
	var n: int = int(s.get("ingots", 0))
	var clay_lumps: int = int(s.get("clay", 0))
	if (n <= 0 and clay_lumps <= 0 and s.get("tools", []).is_empty()) or landing == null or _world == null:
		return
	var GroundPlacement = load("res://scripts/ground_placement.gd")
	var want: Vector2 = landing.land_pos + Vector2(26, 6)
	var spot: Vector2 = GroundPlacement.find_free_ground_near(get_tree(), want, Vector2(24, 12), GroundPlacement.MAP, 200.0)
	if spot == Vector2.INF:
		supplies_note = "No room on the landing for the supply crate: %s" % supplies_text(s)
		push_warning(supplies_note)
		print("SUPPLIES: ", supplies_note)
		return
	var crate: Node2D = (load("res://scenes/Crate.tscn") as PackedScene).instantiate()
	crate.position = spot
	_world.add_child(crate)
	crate.name = "SupplyCrate"
	if n > 0:
		crate.add_item(&"iron_ingot", n)
	if clay_lumps > 0:
		crate.add_item(&"clay", clay_lumps)
		supplies_clay_total += clay_lumps
		ItemLedger.note_made(&"clay", clay_lumps)
	supply_crate = crate
	supplies_total += n
	var PlankPiles = load("res://scripts/plank_piles.gd")
	var guard: Node = get_tree().get_first_node_in_group("held_item_guard")
	if guard != null and not s.get("tools", []).is_empty():
		guard.rebase()
	for t in s.get("tools", []):
		var kind: StringName = StringName(t["kind"])
		var dur: int = int(round(float(ToolWear.max_of(kind)) * float(int(t["percent"])) / 100.0))
		var placed: bool = false
		for box in get_tree().get_nodes_in_group("toolboxes"):
			if not box.is_carried() and box.has_room(kind) and box.add_item(kind, 0, dur):
				placed = true
				break
		if not placed:
			var Items = load("res://scripts/items.gd")
			var at: Vector2 = PlankPiles.free_spot(get_tree(), spot + Vector2(0, 14), GroundPlacement.MAP, spot + Vector2(0, 14))
			if Items.is_item(kind):
				Items.spawn(kind, _world, at, 0, dur)
			else:
				PlankPiles.spawn_tool(kind, _world, at, dur)
	print("SUPPLIES: %s (crate at %s)" % [supplies_text(s), str(spot)])

static func _number_word(n: int) -> String:
	return ["no one", "one", "two", "three", "four", "five", "six", "seven", "eight"][clampi(n, 0, 8)]

# --- The settlers step off the ship; colonists go aboard -----------------------------------------------------------------------------

# The gangplank is laid while the ship is docked and pulled in otherwise. When the ship is due to leave it waits (its clock stands still) until the gangplank is empty and pulled in.
func _gangplank_step(now: float, delta: float) -> void:
	var dt: float = maxf(0.0, now - _last_now) if _last_now >= 0.0 else 0.0
	_last_now = now
	if gangplank == null:
		return
	gangplank.want_open = state == State.DOCKED
	if state == State.DEPARTING and not gangplank.is_retracted():
		arrived_at += dt
		_gang_wait += delta
		if _gang_wait > gangplank_clear_seconds:
			gangplank.clear_people()
	else:
		_gang_wait = 0.0

func _tick_landing(delta: float) -> void:
	if _to_land.is_empty() or state != State.DOCKED or (gangplank != null and not gangplank.is_open()):
		return
	if mode == Mode.OFFSHORE and not boat_ashore:
		return
	_land_timer -= delta
	if _land_timer > 0.0:
		return
	_land_timer = settler_gap_seconds
	_land_one()

func _land_one() -> void:
	if _to_land.is_empty() or colony == null:
		return
	var background: StringName = StringName(_to_land.pop_front())
	# (he steps off at the foot of the gangplank; with it not laid - the ship left in a hurry, the clock jumped - he is put ashore at the end of the boardwalk, never in the water)
	var foot: Vector2 = landing.gangway_foot()
	if gangplank != null and not gangplank.walkable:
		foot = Vector2(foot.x, gangplank.tip_edge - float(gangplank.dir) * 8.0)
	colony.spawn_settler(background, foot)
	settlers_total += 1
	settlers_arrived.emit(1)
	if _to_land.is_empty():
		_report_beds()

func _land_all_now() -> void:
	while not _to_land.is_empty():
		_land_one()

# "3 colonists, 2 beds" when somebody has no bed to go to.
func _report_beds() -> void:
	if colony == null:
		return
	var hud: Node = get_tree().get_first_node_in_group("hud")
	var beds: int = colony.total_beds()
	# (the arrival message stays up with the bed count under it)
	var note: String = colony.arrival_note
	colony.arrival_note = ""
	if colony.colonists.size() > beds and hud != null:
		var count: String = "%d colonists, %d bed%s" % [colony.colonists.size(), beds, "" if beds == 1 else "s"]
		hud.say(count if note == "" else note + "\n" + count)

# A colonist walked up the gangway: the ship takes him. (His hands are empty and his claims are gone: the order AI did that before he got here.)
func board(colonist: Node) -> void:
	if not is_docked() or colonist == null or not is_instance_valid(colonist) or colonist.dead:
		return
	var who: String = colonist.display_name
	passengers_total += 1
	colony.remove_colonist(colonist, "left")
	colonist_boarded.emit(who)
	var hud: Node = get_tree().get_first_node_in_group("hud")
	if hud != null:
		hud.say("%s sailed home." % who)

# --- Saving and loading (the game has no save slot yet: this is the data it will store) ----------------------------------------------

func save_state() -> Dictionary:
	return {
		"state": int(state), "next_arrival": next_arrival, "arrived_at": arrived_at, "ships_arrived": ships_arrived,
		"agreed": agreed, "agreed_people": agreed_people.duplicate(), "last_reply_sent": last_reply_sent,
		"offer": offer, "offer_people": offer_people.duplicate(), "reply": reply, "reply_is_sent": reply_is_sent,
		"letters": letters.duplicate(true), "to_land": _to_land.duplicate(), "passengers_total": passengers_total, "settlers_total": settlers_total,
	}

func load_state(d: Dictionary) -> void:
	state = int(d.get("state", 0)) as State
	next_arrival = float(d.get("next_arrival", next_arrival))
	arrived_at = float(d.get("arrived_at", 0.0))
	ships_arrived = int(d.get("ships_arrived", 0))
	agreed = int(d.get("agreed", 0))
	agreed_people = Array(d.get("agreed_people", []))
	last_reply_sent = bool(d.get("last_reply_sent", true))
	offer = int(d.get("offer", 0))
	offer_people = Array(d.get("offer_people", []))
	reply = int(d.get("reply", 0))
	reply_is_sent = bool(d.get("reply_is_sent", false))
	letters = Array(d.get("letters", [])).duplicate(true)
	_to_land = Array(d.get("to_land", []))
	passengers_total = int(d.get("passengers_total", 0))
	settlers_total = int(d.get("settlers_total", 0))

# --- Debug -------------------------------------------------------------------------------------------------------------------------

# The debug key (F9 in Colony) calls the ship at once: it comes in now (the next one is still the usual interval after this one).
func call_ship_now() -> void:
	if state != State.AWAY:
		return
	next_arrival = _now()
	_arrive(next_arrival)
