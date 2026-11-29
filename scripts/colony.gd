extends Node2D

# Keeps track of the colonists: who is housed, who moves into which finished building,
# and the HUD. Placed in the main scene beside the LandingPoint marker.

const COLONIST_SCENE: PackedScene = preload("res://scenes/Colonist.tscn")

# How many settlers one approved batch brings (see request_settler_batch).
@export var batch_size: int = 1
# The "Colonists / Housed / Free beds" counter: Always, or Useful = only once there is something to
# count (a house to live in, or someone housed) and for counter_linger seconds after it changes.
enum CounterMode { ALWAYS, USEFUL }
@export var counter_mode: CounterMode = CounterMode.USEFUL
@export var counter_linger: float = 4.0
# Free colonists (no house, not inside a building, not busy) wander near the MainCharacter and
# follow him when he leaves. Off: they wander round the LandingPoint as before.
@export var free_colonists_follow_player: bool = true
# The daily routine (replaces the old "come out for a stroll"): housed colonists are out by day and
# behave like free colonists (near the player, following him), go home to sleep at dusk, and wake at
# dawn; unhoused colonists sleep where they stand at night. Off: housed colonists stay inside for good.
@export var colonists_follow_schedule: bool = true
# They wander to points this far (in grid cells) from him...
@export var follow_radius_cells: float = 3.0
# ...and if he gets further away than this they stop and walk after him.
@export var leash_distance_cells: float = 5.0
# More than twice the leash away they hurry (their speed times this).
@export var catch_up_multiplier: float = 1.5
# They keep at least this far (px) from him, and this far (px) from each other.
@export var follow_min_distance: float = 20.0
@export var follow_spread: float = 16.0

@export_group("Orders")
# FOLLOW / ASSIST: he walks after the player once he is further than follow_distance_px and stops at follow_stop_px (plus a little
# random slack). His catch-up speed is at most follow_catchup_multiplier of his own, and never faster than the player walks when the
# player is slowed by tiredness.
@export var follow_distance_px: float = 48.0
@export var follow_stop_px: float = 28.0
@export var follow_catchup_multiplier: float = 1.15
# ASSIST: how far from the player he looks for work to copy, how long after the player's last work he stops copying, and how fast he works
# (his swings take 1 / friend_work_efficiency as long as the player's, on top of his tiredness and hunger).
@export var assist_radius_px: float = 160.0
@export var assist_idle_seconds: float = 4.0
@export var friend_work_efficiency: float = 0.8
# When true (the default, for every colonist) he works with a tool he has fetched (a toolbox first, then a loose one within
# ToolConfig.tool_fetch_radius_px), keeps it while there is work for it and puts it back; with none to be had he says so and does not work
# at it ("No axe available."). Off: he works without tools. The tool table and the timings are in tool_config.gd.
@export var friend_needs_tools: bool = true
# THE FARMER ROLE (farm_jobs.gd). SEED: he keeps enough seed in stock for the next sowing of his zones - the SEED TARGET = (the cells still to be tilled or sown) x 1 seed + farm_seed_buffer
# (never more than the seed bags can hold) - and threshes sheaves first, before sowing more, whenever the seed in stock is below it and sheaves are in stock, and stops at the target.
# farm_seed_reserve is the number of sheaves he leaves un-threshed for the Cook's bread: he threshes only while MORE than that many sheaves are in stock, so the Cook always gets the
# rest - with one exception: with NO seed at all a sheaf of the reserve is threshed too (an empty field is worse than no bread). Defaults: buffer 2 and reserve 3: a first harvest of
# 10 sheaves seeds the next sowing (a bag of 6 is threshed from 2 sheaves) and leaves the Cook the rest; a field of 20 cells needs about 7 sheaves a season, so it sustains itself
# and the bread comes from the surplus. A phase he cannot do (no hoe, no seeds, no water, no way to the cell) is left alone for farm_skip_seconds.
@export var farm_seed_reserve: int = 3
@export var farm_seed_buffer: int = 2
@export var farm_skip_seconds: float = 30.0
# THE MINER ROLE (mine_jobs.gd) and the Dig marks (mine_interior.gd). ORE_BATCH: he digs a run of marked cells first and carries the loose ore and stone out when there are no more
# marks he can reach, or when more than this many loose things lie near him (one at a time: one thing in his hands, so the pickaxe goes back into the toolbox outside, the things are carried
# out one by one and the pickaxe comes back). MINER_PLACES_TORCHES / TORCH_SPACING: when he digs a tunnel at least this many cells from the nearest light and he has a torch (MINER_TORCH_POCKET
# of them are taken from the toolbox with the pickaxe and put back when he is done), he sets one at his feet and goes on. Digging never needs light: without torches he works in the dark.
@export_group("Mine work")
@export var ore_batch: int = 4
@export var miner_places_torches: bool = true
@export var torch_spacing: int = 6
@export var miner_torch_pocket: int = 4
@export var miner_assist_radius_cells: float = 7.0
@export_group("")
# THE COOK ROLE (cook_jobs.gd): he bakes until this much flatbread is in storage (crates and tables; what he holds does not count) and then waits ("Enough bread").
# It is changed in the Orders panel (0 to 20).
@export var bread_target: int = 6
# How many people a room may already show before a following colonist waits at the door instead.
@export var visitor_limit: int = 4
# Prints once a second, for every colonist, his stance, roles, tasks, the job he picked and why each candidate was not possible (for finding
# out why a colonist does nothing). Each colonist's order AI has the same flag (debug_job_log) for just him.
@export var debug_job_log: bool = false
# The quick order key (F): toggles Follow me / Stay here for the colonist within this many pixels (10 tiles).
@export var order_toggle_distance_px: float = 320.0

# THE REGISTRY of everybody alive and ashore (the friend, then the settlers): a colonist is added when he lands and taken out when he dies (colonist_died) or sails
# home (remove_colonist); nothing else looks for "the" colonist.
var colonists: Array = []
# The ship, its landing and the letters (ship_manager.gd).
var ship: Node = null
# The colonist the player is giving orders to in the colonist list (colonist_list.gd), or null.
var selected: Node = null
# The shared designations any free colonist may take (anyone_owner.gd).
var anyone: Node = null
# The colonist list (colonist_list.gd).
var colonist_list: Node = null
var rng := RandomNumberGenerator.new()
signal colonist_added(colonist: Node)
signal colonist_removed(colonist: Node, reason: String)
# The JobBoard (job_board.gd): roles and designated tasks plug in there.
var job_board: Node = null
var _clock: float = 0.0
var _counter_until: float = 0.0
# Where the MainCharacter was last seen (he is hidden while sawing; they use this then).
var last_player_position: Vector2 = Vector2.ZERO

@onready var landing: Marker2D = get_node("../LandingPoint")
@onready var count_label: Label = $Hud/CountLabel

func _ready() -> void:
	add_to_group("colony")
	job_board = load("res://scripts/job_board.gd").new()
	job_board.name = "JobBoard"
	add_child(job_board)
	bubbles = load("res://scripts/speech_bubbles.gd").new()
	bubbles.name = "SpeechBubbles"
	add_child(bubbles)
	# (the Miner's jobs are compiled now, not in the middle of a frame the first time somebody goes into the mine: a Hauler asks for them as soon as there is ore lying there)
	load("res://scripts/mine_jobs.gd")
	# The marks of the colonists' tasks, and the designation mode that makes them (designation_mode.gd).
	var designation: Node2D = load("res://scripts/designation_mode.gd").new()
	designation.name = "Designation"
	add_child(designation)
	# Debug builds check every frame that nobody holds two things and that no tool is held twice, duplicated or lost (held_item_guard.gd).
	if OS.is_debug_build():
		var guard: Node = load("res://scripts/held_item_guard.gd").new()
		add_child(guard)
		# ... and that no colonist is left invisible, transparent or blank (colonist_view_guard.gd); F8 shows where the colonists are.
		var view_guard: Node = load("res://scripts/colonist_view_guard.gd").new()
		add_child(view_guard)
	# The counter is the UI's crisp text, top-left.
	var old_hud: Node = get_node_or_null("Hud")
	if old_hud != null:
		old_hud.queue_free()
	count_label = Ui.screen_label("small")
	var player: Node2D = get_node_or_null("../MainCharacter")
	if player != null:
		last_player_position = player.global_position
	for building in get_tree().get_nodes_in_group("buildings"):
		_watch(building)
	get_tree().node_added.connect(_on_node_added)
	rng.randomize()
	anyone = AnyoneOwner.new()
	anyone.name = "Anyone"
	add_child(anyone)
	# The ship and its landing, and the letters (the ship comes every ship_interval_days; the first on day 3).
	ship = ShipManager.new()
	ship.name = "ShipManager"
	add_child(ship)
	ship.setup(self, get_parent(), landing.global_position)
	colonist_list = ColonistList.new()
	colonist_list.name = "ColonistList"
	add_child(colonist_list)
	colonist_list.setup(self)
	# the cursor hover freeze and the generous click on a colonist (colonist_picker.gd)
	var picker := ColonistPicker.new()
	picker.name = "ColonistPicker"
	add_child(picker)
	var letters_ui: Node = load("res://scripts/ship_hud.gd").new()
	letters_ui.name = "ShipHud"
	add_child(letters_ui)
	# The player's friend arrives with the game (deferred: the scene is still being set up). A loaded game brings its own people.
	if get_parent().get("restoring") != true:
		_spawn_colonists.call_deferred(1)

func _exit_tree() -> void:
	# (the counter is the UI's: it goes with the world, or every loaded game would leave one behind)
	if is_instance_valid(count_label):
		count_label.queue_free()

func _unhandled_input(event: InputEvent) -> void:
	# F9 (debug builds only) calls the ship at once.
	if OS.is_debug_build() and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F9 and not event.ctrl_pressed:
		if ship != null:
			ship.call_ship_now()
		get_viewport().set_input_as_handled()
	# Ctrl+J (debug builds only): everybody Frightened calms down at once.
	elif OS.is_debug_build() and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_J and event.ctrl_pressed:
		var calmed: int = calm_everyone()
		var hud_j: Node = get_tree().get_first_node_in_group("hud")
		if calmed == 0 and hud_j != null:
			hud_j.say("Debug: nobody is frightened")
		get_viewport().set_input_as_handled()
	# F: the colonist near him follows (Follow me) or stays (Stay here), whichever he was not doing.
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F and not event.ctrl_pressed and not event.shift_pressed and not event.alt_pressed and not Ui.any_panel_open():
		toggle_nearest_order()
		get_viewport().set_input_as_handled()

# The quick toggle: Follow me <-> Stay here for the nearest colonist within order_toggle_distance_px. Returns what it did.
func toggle_nearest_order() -> String:
	var player: Node2D = get_node_or_null("../MainCharacter")
	if player == null:
		return ""
	var best = null
	var best_d: float = order_toggle_distance_px
	for c in get_tree().get_nodes_in_group("colonists"):
		if c.dead:
			continue
		var d: float = c.global_position.distance_to(player.global_position)
		if d <= best_d:
			best_d = d
			best = c
	if best == null:
		return ""
	var hud: Node = get_tree().get_first_node_in_group("hud")
	var why: String = best.talk_block_reason()
	if why != "":
		if hud != null:
			hud.say(why)
		return why
	var scared: String = best.scared_refusal()
	if scared != "":
		if hud != null:
			hud.say(scared)
		return scared
	var Orders = load("res://scripts/colonist_orders.gd")
	var next: int = Orders.Stance.STAY if best.orders.stance == Orders.Stance.FOLLOW else Orders.Stance.FOLLOW
	best.set_stance(next)
	Ui.sfx("ui_click")
	var text: String = "%s: %s" % [best.display_name, Orders.ACK[next]]
	if hud != null:
		hud.say(text)
	return text

# --- Frightened (colonist_fear.gd) ----------------------------------------------------------------------------------------

# The speech bubbles over the colonists' heads.
var bubbles: Node = null
# What the HUD is to add to the next "N colonists, M beds" line (the arrival message of a Frightened settler).
var arrival_note: String = ""
# The ones who calmed down in the last moments (named together in one message).
const CALM_TOGETHER_SECONDS: float = 4.0
var _calmed_names: Array = []
var _calmed_at: float = -100.0

# "Jack has calmed down" ("Jack and Nell have calmed down" when they come to it together).
func note_calmed(colonist: Node) -> void:
	if _clock - _calmed_at > CALM_TOGETHER_SECONDS:
		_calmed_names.clear()
	_calmed_at = _clock
	_calmed_names.append(colonist.display_name)
	var hud: Node = get_tree().get_first_node_in_group("hud")
	if hud != null:
		hud.say("%s %s calmed down" % [_name_list(_calmed_names), "has" if _calmed_names.size() == 1 else "have"])

# The arrival message of Frightened settlers (those who land one after another are named together).
const ARRIVE_TOGETHER_SECONDS: float = 8.0
var _arrived_names: Array = []
var _arrived_at: float = -100.0

func note_arrived(colonist: Node) -> void:
	if _clock - _arrived_at > ARRIVE_TOGETHER_SECONDS:
		_arrived_names.clear()
	_arrived_at = _clock
	_arrived_names.append(colonist.display_name)
	arrival_note = "%s came ashore. They are afraid to step onto this land. Give them a day." % _name_list(_arrived_names)
	var hud: Node = get_tree().get_first_node_in_group("hud")
	if hud != null:
		hud.say(arrival_note)

# "Jack", "Jack and Nell", "Jack, Nell and Ivo".
func _name_list(names: Array) -> String:
	if names.size() < 2:
		return "" if names.is_empty() else String(names[0])
	return "%s and %s" % [", ".join(names.slice(0, -1)), names[-1]]

# Everybody who is Frightened calms down now (the debug key). How many there were.
func calm_everyone() -> int:
	var n: int = 0
	for c in colonists:
		if is_instance_valid(c) and c.fear != null and c.fear.active:
			c.fear.calm()
			n += 1
	return n

# The point free colonists gather round: the MainCharacter, or where he was last seen.
func player_anchor() -> Vector2:
	# While he is inside a house the free colonists wait outside, near its door.
	var player: Node = get_node_or_null("../MainCharacter")
	if player != null and player.inside_building != null and is_instance_valid(player.inside_building):
		return player.inside_building.door_position() + Vector2(0, 14)
	return last_player_position

func _process(delta: float) -> void:
	var player: Node2D = get_node_or_null("../MainCharacter")
	if player != null and player.visible:
		last_player_position = player.global_position
	_clock += delta
	var text: String = "Colonists: %d  Housed: %d  Free beds: %d" % [colonists.size(), _housed_count(), _free_beds()]
	if count_label.text != text:
		count_label.text = text
		# (Not for the start-up changes: the friend landing.)
		if _clock > 1.5:
			_counter_until = _clock + counter_linger
	count_label.position = Ui.snap(Vector2(Ui.px(12), Ui.px(10)))
	var useful: bool = _housed_count() > 0 or _free_beds() > 0
	count_label.visible = counter_mode == CounterMode.ALWAYS or useful or _clock < _counter_until

# PLACEHOLDER for the Council: called when a batch of settlers has been approved. Brings
# `count` colonists (default: batch_size) to the LandingPoint, but only when that many
# beds in finished houses are free and not already earmarked for colonists with no home.
# Returns true if they came.
func request_settler_batch(count: int = 0) -> bool:
	var wanted: int = count if count > 0 else batch_size
	if _free_beds() - _unhoused_count() < wanted:
		var hud = get_tree().get_first_node_in_group("hud")
		if hud != null:
			hud.say("No free houses for new settlers")
		return false
	_spawn_colonists(wanted)
	return true

# The first colonist to land is the friend (his own look); every settler after him gets a look nobody wears.
var _friend_landed: bool = false

func _next_palette() -> CharacterPalette:
	if not _friend_landed:
		_friend_landed = true
		return load(PaletteList.FRIEND_PATH) as CharacterPalette
	return PaletteList.unused_palette(get_tree())

# The friend waits for the first frames of a landing the player chose (ShipManager sets hold_friend; land_held_friend lands him beside the player).
var hold_friend: bool = false
var _held_count: int = 0
# Where the friend steps ashore (a landing the player chose: beside the player); Vector2.INF = at the landing point.
var friend_start: Vector2 = Vector2.INF

func land_held_friend() -> void:
	hold_friend = false
	if _held_count > 0 and colonists.is_empty():
		var n: int = _held_count
		_held_count = 0
		_spawn_colonists(n)

func _spawn_colonists(count: int) -> void:
	if hold_friend and colonists.is_empty() and not _friend_landed:
		_held_count = count
		return
	for i in count:
		var colonist: Colonist = COLONIST_SCENE.instantiate()
		colonist.landing_position = landing.global_position
		colonist.is_friend = colonists.is_empty() and not _friend_landed
		colonist.palette = _next_palette()
		if not colonist.is_friend:
			colonist.display_name = SettlerData.pick_name(names_in_use(), rng)
		# A batch spreads out a little so nobody stands exactly on top of another.
		colonist.position = landing.global_position + Vector2(i * 6.0, 0.0)
		if colonist.is_friend and friend_start != Vector2.INF:
			colonist.position = friend_start
		# Same y-sorted parent as the other characters.
		get_parent().add_child(colonist)
		colonist.became_unhoused.connect(_on_colonist_unhoused)
		colonist.released.connect(_on_colonist_unhoused)
		colonists.append(colonist)
		colonist_added.emit(colonist)
	print("%d colonist(s) landed" % count)
	_assign_colonists()

# A settler steps off the ship at `at` (the foot of the gangway): a name nobody alive has, a look nobody wears, a background and the role that matches it (stance Free); with food and
# energy at about 80%, and walks up to the landing point. He is exactly the friend's kind of colonist: the same scene, needs, beds, tools and animations.
func spawn_settler(background: StringName, at: Vector2) -> Node:
	var colonist: Colonist = COLONIST_SCENE.instantiate()
	colonist.landing_position = landing.global_position
	colonist.display_name = SettlerData.pick_name(names_in_use(), rng)
	colonist.background = background
	colonist.palette = PaletteList.unused_palette(get_tree())
	colonist.position = at
	get_parent().add_child(colonist)
	colonist.became_unhoused.connect(_on_colonist_unhoused)
	colonist.released.connect(_on_colonist_unhoused)
	colonists.append(colonist)
	# (he arrives with the role his background fits - a farmer is a Farmer, a woodcutter a Lumberjack, a carpenter a Builder, a cook a Cook, a labourer has none - on the stance Free. The
	# background itself is fixed; the role is only his starting role: the player can change it at any time, and the 1.15 bonus is his only while the role matches the background.)
	var starting_role: StringName = SettlerData.role_of(background)
	if starting_role != &"" and colonist.orders != null and not colonist.orders.roles.has(starting_role):
		colonist.orders.roles.append(starting_role)
	colonist.hunger.value = 80.0
	colonist.rest.value = 80.0
	# (down the quay and up onto the land behind it, then to the old landing point's neighbourhood)
	var ashore: Vector2 = ship.land_point() if ship != null and ship.land_point() != Vector2.ZERO else landing.global_position
	colonist.walk_off_ship(ashore + Vector2(rng.randf_range(-14.0, 14.0), rng.randf_range(-6.0, 6.0)))
	# (setting foot on this land is a sin to them: Frightened for their first day)
	if colonist.fear.start():
		note_arrived(colonist)
	colonist_added.emit(colonist)
	print("%s (%s) came ashore" % [colonist.display_name, background])
	_assign_colonists()
	return colonist

func names_in_use() -> Array:
	var out: Array = []
	for c in colonists:
		if is_instance_valid(c):
			out.append(c.display_name)
	return out

# Beds in all: what the finished buildings hold (housed + free).
func total_beds() -> int:
	var n: int = 0
	for building in get_tree().get_nodes_in_group("buildings"):
		if building.has_method("has_bedroom") and building.has_bedroom():
			n += building.capacity
	return n

# A colonist leaves the colony for good (he sailed home: the ship took him): off the registry, his bed (his place in a house) free for the next, his claims gone,
# nothing in his hands (the order AI saw to that), his look back in the pool. Dying has its own way out (Colonist.die, then colonist_died): the body stays.
func remove_colonist(colonist: Node, reason: String = "left") -> void:
	if colonist == null or not is_instance_valid(colonist):
		return
	colonist.order_ai.release_all(false, false)
	colonist.eat.abort()
	if colonist.work_claim != null and is_instance_valid(colonist.work_claim) and colonist.work_claim.has_method("cancel_request"):
		colonist.work_claim.cancel_request()
	colonist.work_claim = null
	colonist._forget_bed()
	colonist.rest.stop_sleep()
	if colonist.home != null and is_instance_valid(colonist.home):
		colonist.home.residents.erase(colonist)
	colonist.home = null
	colonist.leave_ordered = false
	colonists.erase(colonist)
	if selected == colonist:
		selected = null
	colonist.remove_from_group("colonists")
	colonist.remove_from_group("eaters")
	colonist.leaving_world(reason)
	colonist_removed.emit(colonist, reason)
	_assign_colonists()

func _watch(building: Building) -> void:
	if not building.built.is_connected(_on_building_built):
		building.built.connect(_on_building_built)

func _on_node_added(node: Node) -> void:
	if node is Building:
		_watch(node)

func _on_building_built(_building: Building) -> void:
	_assign_colonists()

func _on_colonist_unhoused(_colonist: Colonist) -> void:
	_assign_colonists()

# A colonist has died: he no longer counts, and his bed (if any) is free for the next.
func colonist_died(colonist: Colonist) -> void:
	colonists.erase(colonist)
	if selected == colonist:
		selected = null
	colonist_removed.emit(colonist, "died")
	_assign_colonists()

# Every free bed in a finished building gets the nearest colonist who has no home and
# has not been sent anywhere yet. The bed is claimed the moment he is chosen, so no bed
# or colonist is ever claimed twice.
func _assign_colonists() -> void:
	var assigned: bool = true
	while assigned:
		assigned = false
		for building in get_tree().get_nodes_in_group("buildings"):
			if building.free_beds() <= 0:
				continue
			var colonist = _nearest_unhoused(building.door_position())
			if colonist == null:
				return
			building.residents.append(colonist)
			colonist.move_in(building)
			assigned = true

# First come, first served: the colonist who has been here longest and has no bed gets the free one (the registry is in order of arrival). A bed is his
# for as long as he lives and stays (nobody takes it from him), and it is free again the moment he dies or sails.
func _nearest_unhoused(_from: Vector2):
	for colonist in colonists:
		if is_instance_valid(colonist) and colonist.is_unhoused() and not colonist.is_claimed():
			return colonist
	return null

func _unhoused_count() -> int:
	var n: int = 0
	for colonist in colonists:
		if colonist.is_unhoused():
			n += 1
	return n

func _housed_count() -> int:
	return colonists.size() - _unhoused_count()

# Beds in finished houses that nobody has claimed (0 until the player has built a house, or while every bed is taken): a settler needs one.
func free_houses() -> int:
	return _free_beds()

# Beds in finished buildings that nobody has claimed.
func _free_beds() -> int:
	var n: int = 0
	for building in SpatialIndex.counted(get_tree().get_nodes_in_group("buildings")):
		n += building.free_beds()
	return n

# --- Saving and loading (the game has no save slot yet: this is what it will store, and load_state puts back) ------------------------------------------------

func save_state() -> Dictionary:
	var people: Array = []
	for c in colonists:
		if not is_instance_valid(c):
			continue
		people.append({
			"name": c.display_name, "friend": c.is_friend, "background": String(c.background),
			"hat": c.palette.hat_color.to_html(false) if c.palette != null else "", "pants": c.palette.pants_color.to_html(false) if c.palette != null else "",
			"palette_name": c.palette.palette_name if c.palette != null else "",
			"hunger": c.hunger.value, "rest": c.rest.value, "x": c.position.x, "y": c.position.y,
			"nights_without_bed": c.nights_without_bed, "wants_leave": c.wants_leave, "leave_reason": c.leave_reason, "leave_ordered": c.leave_ordered,
			"stance": c.orders.stance, "roles": c.orders.roles.map(func(r) -> String: return String(r)),
			# (clock-seconds of fear still to come, 0 = calm)
			"fear_left": c.fear.remaining(),
			"held": held_state(c.order_ai.hands), "pocket_torches": c.order_ai.pocket_torches,
		})
	var player: Node = get_tree().get_first_node_in_group("player")
	return {"colonists": people, "ship": ship.save_state() if ship != null else {}, "workshop": workshop_state(), "player_held": held_state(player.hands) if player != null else {}}

# What a pair of hands holds, with how worn it is (so a tool in a hand is saved like one in a box).
func held_state(hands) -> Dictionary:
	if hands == null or hands.kind == &"":
		return {}
	return {"kind": String(hands.kind), "amount": int(hands.amount), "dur": int(hands.durability), "tool": hands.as_tool}

func restore_held(hands, entry: Dictionary) -> void:
	if hands == null or entry.is_empty():
		return
	hands.clear()
	hands.pick_up(load("res://scripts/items.gd").canonical(StringName(entry["kind"])), int(entry.get("amount", 1)), bool(entry.get("tool", false)), int(entry.get("dur", -1)))

# The toolboxes, forges and crates: what is in them, each tool with its durability, the forge's queue, the ingots. (Matched back by place when it is loaded.)
func workshop_state() -> Dictionary:
	var out: Dictionary = {"toolboxes": [], "forges": [], "crates": []}
	for group in out.keys():
		for n in get_tree().get_nodes_in_group(group):
			if n.has_method("save_state"):
				out[group].append({"x": n.global_position.x, "y": n.global_position.y, "state": n.save_state()})
	# the large stones lying about (a dragged one is saved where it lies): their own kind, saved as such ("large_stone"), never as a log
	# the mine: the dug cells, the ore left, the torches and the things lying down there, and whether the player is underground
	var player_now: Node = get_tree().get_first_node_in_group("player")
	out["underground"] = player_now != null and player_now.inside_building is MineEntrance
	var mine: Node = get_tree().get_first_node_in_group("mine_interiors")
	out["mine"] = mine.save_state() if mine != null else {}
	# what has been unlocked (the campaign's stars), the clay deposits and pits, and the charcoal burns and bloomeries with their loads, timers and linings
	out["unlocks"] = Unlocks.save_state()
	out["clay"] = []
	for group in ["clay_deposits", "clay_pits"]:
		for cd in get_tree().get_nodes_in_group(group):
			if not cd.is_queued_for_deletion():
				out["clay"].append(cd.save_state())
	out["fire_works"] = []
	for fw in get_tree().get_nodes_in_group("fire_works"):
		if not fw.is_queued_for_deletion():
			out["fire_works"].append({"x": fw.global_position.x, "y": fw.global_position.y, "kind": fw.works_kind(), "state": fw.save_state()})
	out["stones"] = []
	for s in get_tree().get_nodes_in_group("large_stones"):
		if not s.is_queued_for_deletion():
			out["stones"].append({"kind": String(s.heavy_kind()), "x": s.global_position.x, "y": s.global_position.y, "in_yard": s.in_yard})
	return out

# Puts the saved large stones back: the ones in the world now go, each saved one is made again as a large stone.
func load_stones(list: Array) -> void:
	var parent: Node = null
	for s in get_tree().get_nodes_in_group("large_stones").duplicate():
		parent = s.get_parent()
		s.remove_from_group("large_stones")
		s.queue_free()
	if parent == null:
		parent = get_tree().get_first_node_in_group("player").get_parent()
	for e in list:
		if StringName(e.get("kind", "large_stone")) != &"large_stone":
			continue
		var stone: Node2D = load("res://scripts/large_stone.gd").spawn(parent, Vector2(float(e["x"]), float(e["y"])))
		stone.position = Vector2(float(e["x"]), float(e["y"]))
		stone.in_yard = bool(e.get("in_yard", false))

func load_workshop(d: Dictionary) -> void:
	if d.has("unlocks"):
		Unlocks.load_state(d["unlocks"])
	for entry in d.get("clay", []):
		var cell := Vector2i(int(entry["cell"][0]), int(entry["cell"][1]))
		for group in ["clay_deposits", "clay_pits"]:
			for cd in get_tree().get_nodes_in_group(group).duplicate():
				if cd.cell == cell:
					cd.load_state(entry)
	var works: Array = get_tree().get_nodes_in_group("fire_works").duplicate()
	for entry in d.get("fire_works", []):
		var at := Vector2(float(entry["x"]), float(entry["y"]))
		for fw in works:
			if fw.global_position.distance_to(at) < 12.0 and fw.works_kind() == String(entry.get("kind", fw.works_kind())):
				fw.load_state(entry["state"])
				works.erase(fw)
				break
	if d.has("stones"):
		load_stones(d["stones"])
	if d.has("mine") and not (d["mine"] as Dictionary).is_empty():
		var entrance: Node = get_tree().get_first_node_in_group("mine_entrances")
		if entrance != null:
			entrance.get_interior().load_state(d["mine"])
			var player_now: Node = get_tree().get_first_node_in_group("player")
			if player_now != null:
				if bool(d.get("underground", false)) and not (player_now.inside_building is MineEntrance):
					player_now.enter_mine_now(entrance)
				elif not bool(d.get("underground", false)) and player_now.inside_building is MineEntrance:
					player_now.leave_mine_now()
	for group in ["toolboxes", "forges", "crates"]:
		var nodes: Array = get_tree().get_nodes_in_group(group).duplicate()
		for entry in d.get(group, []):
			var at := Vector2(float(entry["x"]), float(entry["y"]))
			var best: Node2D = null
			var best_d: float = 12.0
			for n in nodes:
				if n.global_position.distance_to(at) < best_d:
					best_d = n.global_position.distance_to(at)
					best = n
			if best != null:
				best.load_state(entry["state"])
				nodes.erase(best)

# Puts the saved colonists back (the current ones are taken off the books first; the world's buildings are not saved here, so beds are handed out again).
func load_state(d: Dictionary) -> void:
	for c in colonists.duplicate():
		if is_instance_valid(c):
			remove_colonist(c, "loaded")
	colonists.clear()
	for p in d.get("colonists", []):
		var colonist: Colonist = COLONIST_SCENE.instantiate()
		colonist.landing_position = landing.global_position
		colonist.display_name = String(p["name"])
		colonist.is_friend = bool(p["friend"])
		colonist.background = StringName(p["background"])
		var pal := CharacterPalette.new()
		pal.palette_name = String(p.get("palette_name", ""))
		pal.hat_color = Color(String(p["hat"]))
		pal.pants_color = Color(String(p["pants"]))
		colonist.palette = pal
		colonist.position = Vector2(float(p["x"]), float(p["y"]))
		if colonist.is_friend:
			_friend_landed = true
		get_parent().add_child(colonist)
		colonist.became_unhoused.connect(_on_colonist_unhoused)
		colonist.released.connect(_on_colonist_unhoused)
		colonists.append(colonist)
		colonist.hunger.value = float(p["hunger"])
		colonist.rest.value = float(p["rest"])
		colonist.nights_without_bed = int(p["nights_without_bed"])
		colonist.wants_leave = bool(p["wants_leave"])
		colonist.leave_reason = String(p["leave_reason"])
		colonist.leave_ordered = bool(p["leave_ordered"])
		colonist.orders.stance = int(p["stance"])
		colonist.orders.roles.clear()
		for r in p["roles"]:
			colonist.orders.roles.append(StringName(r))
		restore_held(colonist.order_ai.hands, p.get("held", {}))
		colonist.order_ai.pocket_torches = int(p.get("pocket_torches", 0))
		if float(p.get("fear_left", 0.0)) > 0.0:
			colonist.fear.start(float(p["fear_left"]))
		colonist_added.emit(colonist)
	var player_node: Node = get_tree().get_first_node_in_group("player")
	if player_node != null and d.has("player_held"):
		restore_held(player_node.hands, d["player_held"])
	load_workshop(d.get("workshop", {}))
	if ship != null:
		ship.load_state(d.get("ship", {}))
	_assign_colonists()
