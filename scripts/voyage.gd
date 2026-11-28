class_name Voyage
extends Node2D

# THE VOYAGE: the player's own ship and rowboat (replaces the landing choice of part 1, landing_intro.gd, and the automatic opening of part 2).
#
# THE FLOW. A new game starts on the WATER: the island is made (GameStart.intro_preview: the island, its trees, boulders and rocky mounds, nothing of the settlement; no clock, no colony, no ship
# schedule, so game time stands still) and the player steers the SHIP round it (WASD or the arrow keys: smooth, pixel-snapped, never onto land). A small panel names the nearest valid landing
# site and says plain things about it. He drops the ANCHOR where he likes (at least ANCHOR_MIN_LAND_CELLS from land and at most ANCHOR_MAX_SITE_CELLS from a valid site, else it says why), and
# when HE chooses boards the ROWBOAT (it appears at the ship with him in it; ROWBOAT_SPEED_FACTOR of the ship's speed, bobbing, never onto land) and rows to a shore. 'Get off' (E) is offered
# beside a valid shore cell (a beach or flat coast, not a rocky mound or a boulder, not the map's edge, and for the first landing inside a landing site's beach): it puts the player on free
# ground at the shore, leaves the rowboat beached at the water's edge, and the game proper begins (this node emits `landed`; the Shell makes the real world at that site, the clock and the
# ship schedule start there, and the friend steps ashore beside the player).
#
# AFTERWARDS the same node lives on in the real world (it is given `vessel_state`): the player is ashore, the rowboat lies beached and the ship at anchor where he left it. E beside the
# beached rowboat boards it again (Interaction: the candidate "board_boat"), he rows back to the ship ('Board ship'), lifts the anchor and sails, boards the rowboat again... He controls ONE
# vessel at a time and the settlement keeps running while he is afloat (nothing is forced; a hint says so once). With a finished PIER (pier.gd) the ship can be sailed to its end and DOCKED
# (E shows 'Dock'); it then lies in the berth the scheduled ships use (they wait outside until it leaves). The ship is a vessel only the player moves.
#
#   Space: drop / lift the anchor (undock)       E: the one thing that fits (board the rowboat, get off, board the ship, dock)       Q: go ashore from a docked ship
#   Esc is never handled here: it opens the usual pause menu in every phase (Ui.escape_pressed).
#
# THE ART (ART_FILES: the exact filenames looked for, checked when the voyage starts; a missing one gives one console warning and a stand-in): while the cargo is in the boat it is drawn with
# rowboat_loaded.png (the player, the friend, the toolbox and the crate are in the picture); otherwise rowboat_with_main_character.png when the player is in it and rowboat_empty.png when it is tied or
# beached. All three share one canvas and anchor (the bottom-centre of what is drawn), so switching moves nothing. A .json beside a picture (aseprite export) animates it: tags 'idle' and 'rowing'.
#
# THE CARGO (the start of a game): at the FIRST 'Board rowboat' the friend, the toolbox and a crate with the starting resources board with the player (without rowboat_loaded.png they are shown as
# stand-in pictures over the other boat, which move and bob with it; the friend is not a colonist yet: nothing of him ticks, takes orders or paths while he is aboard). Rowing with them is as fast as
# without. If the player goes back to the ship before getting off they stay aboard (the empty rowboat tied alongside shows them); at the first 'Get off' they all come ashore together (the state handed to the
# real world says so: GameStart._unload_cargo and ShipManager._friend_steps_ashore). Later trips carry only the player.
#
# MODES: SAILING (steering the ship), ABOARD (on the ship, anchor down or docked: the rowboat tied alongside), ROWING (steering the rowboat), ASHORE (the player walks; the ship and the beached
# rowboat wait). The rowboat is STOWED (with the ship), AFLOAT or BEACHED.

signal landed(site: Dictionary, state: Dictionary)
signal mode_changed

const WaterMap = preload("res://scripts/water_map.gd")
const GroundPlacement = preload("res://scripts/ground_placement.gd")

enum Mode { SAILING, ABOARD, ROWING, ASHORE }
enum Boat { STOWED, AFLOAT, BEACHED }
# Where the friend, the toolbox and the crate are: still on the SHIP, in the rowboat (BOAT: from the first 'Board rowboat'), or ashore (they came ashore at the first landing).
enum Cargo { SHIP, BOAT, ASHORE }

const SHIP_TEXTURE: String = "res://sprites/ship.png"
const BOAT_CREW_TEXTURE: String = "res://sprites/rowboat_with_main_character.png"
const BOAT_EMPTY_TEXTURE: String = "res://sprites/rowboat_empty.png"
const BOAT_LOADED_TEXTURE: String = "res://sprites/rowboat_loaded.png"
const CRATE_TEXTURE: String = "res://sprites/crate.png"
# The art files looked for, by the name the code uses.
const ART_FILES: Dictionary = {"loaded": BOAT_LOADED_TEXTURE, "crew": BOAT_CREW_TEXTURE, "empty": BOAT_EMPTY_TEXTURE, "crate": CRATE_TEXTURE}

# The ship's top speed (px per second) and the rowboat's share of it: ONE constant, ROWBOAT_SPEED_FACTOR.
const SHIP_SPEED: float = 80.0
const ROWBOAT_SPEED_FACTOR: float = 0.4
# Seconds to reach full speed, and to stop.
const ACCEL_TIME: float = 0.9
const BRAKE_TIME: float = 0.6
const TILE: float = 32.0
# The anchor rules (cells).
const ANCHOR_MIN_LAND_CELLS: float = 3.0
const ANCHOR_MAX_SITE_CELLS: float = 12.0
# How far (px) from the ship's side the boat must be to board it, from the shore to board the beached boat, from the pier to board a docked ship.
const BOARD_SHIP_DX: float = 84.0
const BOARD_SHIP_DY: float = 40.0
const BOARD_BOAT_REACH: float = 44.0
const BOARD_DOCKED_REACH: float = 64.0
# How near the berth (px) the ship must be to dock, and how long it takes to glide in (seconds).
const DOCK_REACH: float = 192.0
const DOCK_SECONDS: float = 1.6
# A first landing must be on the beach of a site: within this many cells of its anchor cell.
const SITE_REACH_CELLS: float = 3.0
# The shore cells inside the land square keep this many cells from its edge (the map-edge rule of the placement).
const EDGE_MARGIN: int = 1
const STATUS_SECONDS: float = 4.0
const FLAG_COLOUR: Color = Color(0.85, 0.22, 0.18)

const TEXT_TOO_CLOSE: String = "Too close to land: the anchor needs 3 cells of open water."
const TEXT_TOO_FAR: String = "Too far from a landing site: sail within 12 cells of a flag."
const TEXT_NO_SHORE: String = "Row up to a beach to get off."
const TEXT_ROCKS: String = "Rocks here: look for a beach."
const TEXT_EDGE: String = "Too close to the edge of the map."
const TEXT_NO_SITE: String = "No good place to settle here: row to a flag."
const TEXT_NO_ROOM: String = "No room to step ashore here."
const TEXT_BOAT_FAR: String = "Row alongside the ship to board it."
const TEXT_BUSY_BERTH: String = "The supply ship is in the berth."
const TEXT_HANDS: String = "Hands full: put it down first."

static var instance: Voyage = null
# The warnings said about missing art (one for each file), and, for the self-check, another path to look at instead of a file's own.
static var art_warnings: Array[String] = []
static var art_override: Dictionary = {}

# The path of an art file ("loaded", "crew", "empty", "crate") when it is there, else "" (said once on the console).
static func art_path(key: String) -> String:
	var path: String = String(art_override.get(key, ART_FILES[key]))
	if ResourceLoader.exists(path):
		return path
	var line: String = "Voyage art: %s is missing; a stand-in is drawn instead" % path
	if not art_warnings.has(line):
		art_warnings.append(line)
		push_warning(line)
	return ""

# The animations of an aseprite JSON export: {"idle": [[frame rectangle, seconds], ...], "rowing": [...]} from its frame tags (a name with 'row' is the rowing one, 'idle' or 'bob' the idle one;
# without tags every frame is idle). {} when it holds no frames.
static func read_anim(json_text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(json_text)
	if not (parsed is Dictionary) or not (parsed as Dictionary).has("frames"):
		return {}
	var raw: Variant = parsed["frames"]
	var list: Array = (raw as Dictionary).values() if raw is Dictionary else raw
	var frames: Array = []
	for f in list:
		var r: Dictionary = f["frame"]
		frames.append([Rect2(float(r["x"]), float(r["y"]), float(r["w"]), float(r["h"])), maxf(0.02, float(f.get("duration", 100)) / 1000.0)])
	if frames.is_empty():
		return {}
	var out: Dictionary = {}
	var meta: Dictionary = parsed.get("meta", {})
	for tag in meta.get("frameTags", []):
		var tag_name: String = String(tag["name"]).to_lower()
		var key: String = "rowing" if tag_name.contains("row") else ("idle" if tag_name.contains("idle") or tag_name.contains("bob") else "")
		if key != "":
			out[key] = frames.slice(int(tag["from"]), int(tag["to"]) + 1)
	if out.is_empty():
		out["idle"] = frames
	if not out.has("idle"):
		out["idle"] = out["rowing"]
	if not out.has("rowing"):
		out["rowing"] = out["idle"]
	return out

var sites: Array = []
var trees: Array = []
var mode: Mode = Mode.SAILING
var boat_state: Boat = Boat.STOWED
var cargo_state: Cargo = Cargo.SHIP
var docked: bool = false
# The preview world (the first landing is still to come): a landing ends this node's first life and the Shell makes the real world.
var first_landing: bool = true
# For the tests: a steering direction that replaces the keys (Vector2.INF = use the keys).
var test_dir: Vector2 = Vector2.INF
var status_text: String = ""
var is_landing: bool = false

var ship: Craft = null
var boat: Craft = null

var _camera: Camera2D = null
var _panel: PanelContainer = null
var _title: Label = null
var _site_label: Label = null
var _fact_labels: Array[Label] = []
var _status: Label = null
var _hint: Label = null
var _bar: HBoxContainer = null
var _buttons: Dictionary = {}
var _shown_key: String = ""
var _status_left: float = 0.0
var _said: Dictionary = {}
# The one-time hints that were said (in order), for the self-check.
var hint_log: Array[String] = []
var _glide: Dictionary = {}
var nearest_site: Dictionary = {}
var _host: Node = null

# --- The craft: a sprite with a place, a speed, a footprint on the water and a gentle bob -----------------------------------------------------------

class Craft extends Node2D:
	var pos: Vector2 = Vector2.ZERO
	var vel: Vector2 = Vector2.ZERO
	var max_speed: float = Voyage.SHIP_SPEED
	# The footprint on the water: half the width, and how far it reaches north (up) and south (down) of its waterline origin (px).
	var half_w: float = 44.0
	var up: float = 12.0
	var down: float = 2.0
	var east: bool = false
	var bob_amp: float = 1.0
	var bob_period: float = 3.4
	var sprite: Sprite2D = null
	var texture_path: String = ""
	# What is aboard (the friend, the toolbox, the crate: Voyage.CargoArt), or null; it moves and bobs with the craft.
	var cargo_root: Node2D = null
	var _t: float = 0.0
	var _bob: float = 0.0
	# A boat draws rough shapes when it has no picture at all.
	var is_boat: bool = false
	# The picture's animations (Voyage.read_anim), {} for a still picture; which is playing and where in it.
	var anim: Dictionary = {}
	var anim_key: String = ""
	var _frame: int = 0
	var _frame_t: float = 0.0

	func set_cargo(on: bool) -> void:
		if on and cargo_root == null:
			cargo_root = Voyage.CargoArt.new()
			cargo_root.name = "Cargo"
			add_child(cargo_root)
			cargo_root.position = Vector2(0.0, _bob)
		if cargo_root != null:
			cargo_root.visible = on

	func set_texture(path: String) -> void:
		if path == texture_path and sprite != null:
			return
		texture_path = path
		if sprite == null:
			sprite = Sprite2D.new()
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sprite.centered = false
			add_child(sprite)
		anim = {}
		anim_key = ""
		sprite.region_enabled = false
		sprite.texture = null
		if path != "" and ResourceLoader.exists(path):
			sprite.texture = load(path)
			var image: Image = sprite.texture.get_image()
			var json_path: String = path.get_basename() + ".json"
			if FileAccess.file_exists(json_path):
				anim = Voyage.read_anim(FileAccess.get_file_as_string(json_path))
			if not anim.is_empty():
				var first: Rect2 = anim["idle"][0][0]
				sprite.region_enabled = true
				sprite.region_rect = first
				image = image.get_region(Rect2i(first))
				sprite.offset = Vector2.ZERO
				_bob = 0.0
				if cargo_root != null:
					cargo_root.position = Vector2.ZERO
			# (the bottom-centre of what is drawn, not of the picture's empty margin, is the origin: the waterline. Whole pixels.)
			var used: Rect2i = image.get_used_rect()
			sprite.position = Vector2(float(-used.position.x - used.size.x / 2), float(-used.end.y))
		queue_redraw()

	# The stand-in when a boat has no picture file: a hull, its rim and the oars.
	func _draw() -> void:
		if not is_boat or sprite == null or sprite.texture != null:
			return
		var wood := Color("6b4a2c")
		var dark := Color("3a2616")
		draw_rect(Rect2(-17.0, -9.0, 34.0, 8.0), wood)
		draw_rect(Rect2(-18.0, -11.0, 36.0, 2.0), Color("8a6238"))
		draw_line(Vector2(-8.0, -9.0), Vector2(-13.0, -2.0), dark, 1.0)
		draw_line(Vector2(6.0, -9.0), Vector2(11.0, -2.0), dark, 1.0)

	func place(p: Vector2) -> void:
		pos = p
		vel = Vector2.ZERO
		_apply()

	func is_clear(p: Vector2) -> bool:
		return Voyage.footprint_clear(p, half_w, up, down)

	# One step: the velocity follows the wanted direction (smoothly); the move is made one axis at a time so a coast is slid along and the craft stops gently against it.
	func step(delta: float, dir: Vector2) -> void:
		if not is_clear(pos):
			rescue()
		var target: Vector2 = dir.normalized() * max_speed if dir.length() > 0.01 else Vector2.ZERO
		var rate: float = max_speed / (Voyage.ACCEL_TIME if target != Vector2.ZERO else Voyage.BRAKE_TIME)
		vel = vel.move_toward(target, rate * delta)
		var nx: Vector2 = pos + Vector2(vel.x * delta, 0.0)
		if is_clear(nx):
			pos = nx
		else:
			vel.x = 0.0
		var ny: Vector2 = pos + Vector2(0.0, vel.y * delta)
		if is_clear(ny):
			pos = ny
		else:
			vel.y = 0.0
		if absf(vel.x) > 6.0:
			east = vel.x > 0.0
		_apply()

	# Never stuck: a craft that finds itself where it does not fit is moved to the nearest place where it does.
	func rescue() -> void:
		for ring in range(1, 100):
			var r: float = float(ring) * 8.0
			var count: int = maxi(8, int(ceil(TAU * r / 6.0)))
			for k in count:
				var p: Vector2 = (pos + Vector2.from_angle(TAU * float(k) / float(count)) * r).round()
				if is_clear(p):
					pos = p
					vel = Vector2.ZERO
					return

	func _apply() -> void:
		position = pos.round()
		scale.x = -1.0 if east else 1.0

	func _process(delta: float) -> void:
		if not visible or sprite == null:
			return
		if not anim.is_empty():
			# (the picture's own animation: rowing while it moves, else idle; it brings its own bob)
			var want: String = "rowing" if vel.length() > 1.0 else "idle"
			if want != anim_key:
				anim_key = want
				_frame = 0
				_frame_t = 0.0
			var frames: Array = anim[anim_key]
			_frame_t += delta
			while _frame_t >= float(frames[_frame % frames.size()][1]):
				_frame_t -= float(frames[_frame % frames.size()][1])
				_frame += 1
			sprite.region_rect = frames[_frame % frames.size()][0]
			return
		_t += delta
		var b: float = roundf(sin(_t * TAU / bob_period) * bob_amp)
		if b != _bob:
			_bob = b
			sprite.offset = Vector2(0.0, b)
			if cargo_root != null:
				cargo_root.position = Vector2(0.0, b)

# The cargo of the rowboat as stand-ins (only when rowboat_loaded.png is missing), at fixed places over the boat's picture (origin: the waterline under its middle): the friend sits at the stern (one frame of the colonist's picture),
# the crate lies in the bow and the toolbox at the stern.
class CargoArt extends Node2D:
	const FRIEND: String = "res://sprites/colonist_walk.png"
	const CRATE: String = "res://sprites/closed_crate.png"
	const TOOLBOX: String = "res://sprites/toolbox.png"

	func _ready() -> void:
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_prop("Friend", FRIEND, Rect2i(0, 0, 16, 16), Vector2(13.0, -11.0), Color("5b6f8a"))
		var crate_art: String = Voyage.art_path("crate")
		_prop("Crate", crate_art if crate_art != "" else CRATE, Rect2i(), Vector2(-8.0, -3.0), Color("8a6238"))
		_prop("Toolbox", TOOLBOX, Rect2i(), Vector2(10.0, -2.0), Color("6b4a2c"))

	# A sprite (`region` of the picture, or all of it) whose foot is at `foot`; a coloured block when the picture is missing.
	func _prop(prop_name: String, path: String, region: Rect2i, foot: Vector2, colour: Color) -> void:
		var s := Sprite2D.new()
		s.name = prop_name
		s.centered = false
		s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		if ResourceLoader.exists(path):
			var tex: Texture2D = load(path)
			var img: Image = tex.get_image()
			if region.size != Vector2i.ZERO:
				var atlas := AtlasTexture.new()
				atlas.atlas = tex
				atlas.region = Rect2(region)
				s.texture = atlas
				img = img.get_region(region)
			else:
				s.texture = tex
			var used: Rect2i = img.get_used_rect()
			s.position = foot - Vector2(float(used.position.x + used.size.x / 2), float(used.end.y))
		else:
			var image := Image.create(12, 10, false, Image.FORMAT_RGBA8)
			image.fill(colour)
			s.texture = ImageTexture.create_from_image(image)
			s.position = foot - Vector2(6.0, 10.0)
		add_child(s)

# --- Making and finding the world's facts ---------------------------------------------------------------------------------------------------------

# Is a craft with this footprint on open sea (every sample point ocean, inside the map's own cells with a margin)? The pier, the creek and the land are not ocean.
static func footprint_clear(p: Vector2, half_w: float, up: float, down: float) -> bool:
	var lo: Vector2 = Vector2(WaterMap.origin) * TILE + Vector2(half_w + 8.0, up + 24.0)
	var hi: Vector2 = Vector2(WaterMap.origin + Vector2i(WaterMap.cols, WaterMap.rows)) * TILE - Vector2(half_w + 8.0, 24.0)
	if p.x < lo.x or p.y < lo.y or p.x > hi.x or p.y > hi.y:
		return false
	for fx in [-1.0, -0.5, 0.0, 0.5, 1.0]:
		for fy in [-up, down]:
			if not WaterMap.is_ocean(WaterMap.tile_of(p + Vector2(fx * half_w, fy))):
				return false
	return true

# The distance (cells) from a point to the nearest cell that is not ocean (land, creek, pier).
static func land_distance_cells(p: Vector2) -> float:
	var best: float = INF
	var base: Vector2i = WaterMap.tile_of(p)
	var r: int = int(ceil(ANCHOR_MIN_LAND_CELLS)) + 2
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c: Vector2i = base + Vector2i(dx, dy)
			if WaterMap.is_ocean(c):
				continue
			var q: Vector2 = Vector2(clampf(p.x, float(c.x) * TILE, float(c.x + 1) * TILE), clampf(p.y, float(c.y) * TILE, float(c.y + 1) * TILE))
			best = minf(best, p.distance_to(q))
	return best / TILE

static func wanted() -> bool:
	return OS.get_environment("BB_FIXED_START") != "1"

# The middle of the island (the mean of its land cells), in px.
static func island_centre() -> Vector2:
	var sum := Vector2.ZERO
	var n: int = 0
	for y in WaterMap.rows:
		for x in WaterMap.cols:
			var cell := Vector2i(x, y) + WaterMap.origin
			if not WaterMap.is_ocean(cell):
				sum += (Vector2(cell) + Vector2(0.5, 0.5)) * TILE
				n += 1
	return sum / float(maxi(1, n))

# A closed loop of points round the island, `offshore` px beyond the farthest land on each of SAMPLES rays from the middle (smoothed): in the water band, clockwise. It only gives the ship its first
# place (the player steers from there) and the self-check a way that is all sea.
const SAMPLES: int = 360
const OFFSHORE_PX: float = 112.0

static func make_loop(offshore: float = OFFSHORE_PX) -> PackedVector2Array:
	var centre: Vector2 = island_centre()
	var far_r: PackedFloat32Array = PackedFloat32Array()
	far_r.resize(SAMPLES)
	var reach: float = float(maxi(WaterMap.cols, WaterMap.rows)) * TILE
	for i in SAMPLES:
		var dir: Vector2 = Vector2.from_angle(TAU * float(i) / float(SAMPLES))
		var far: float = 0.0
		var r: float = 0.0
		while r < reach:
			if not WaterMap.is_ocean(WaterMap.tile_of(centre + dir * r)):
				far = r
			r += 8.0
		far_r[i] = far
	var smooth: PackedFloat32Array = PackedFloat32Array()
	smooth.resize(SAMPLES)
	for i in SAMPLES:
		var total: float = 0.0
		for k in range(-6, 7):
			total += far_r[posmod(i + k, SAMPLES)]
		smooth[i] = total / 13.0
	var out := PackedVector2Array()
	for i in SAMPLES:
		var radius: float = maxf(smooth[i] + offshore, far_r[i] + offshore * 0.75)
		out.append((centre + Vector2.from_angle(TAU * float(i) / float(SAMPLES)) * radius).round())
	return out

static func loop_is_water(points: PackedVector2Array) -> bool:
	for i in points.size():
		var a: Vector2 = points[i]
		var b: Vector2 = points[(i + 1) % points.size()]
		var steps: int = maxi(1, int(ceil(a.distance_to(b) / 4.0)))
		for k in steps + 1:
			if not WaterMap.is_ocean(WaterMap.tile_of(a.lerp(b, float(k) / float(steps)))):
				return false
	return true

# Where the ship starts: the loop point nearest the north-west corner of the map (the same first view every time), moved to open water if it is not.
static func start_position() -> Vector2:
	var loop: PackedVector2Array = make_loop()
	var best: Vector2 = loop[0]
	var corner: Vector2 = Vector2(WaterMap.origin) * TILE
	for p in loop:
		if p.distance_to(corner) < best.distance_to(corner):
			best = p
	return best

# The state a real world starts from for a landing at `site` (the self-check, the bug-bash and the tests: a landing without the sailing): the ship at anchor off the site, the rowboat beached in front of it.
static func state_for_site(site: Dictionary, all_sites: Array, tree_points: Array) -> Dictionary:
	var sea: Vector2i = site["sea"]
	var shore_c: Vector2 = site["point"]
	var water: Vector2 = shore_c + Vector2(sea) * 26.0
	var ship_at: Vector2 = shore_c + Vector2(sea) * 6.0 * TILE
	var t: Vector2 = Vector2(LandingSites.tangent(sea))
	var inland: Vector2 = Vector2(-sea.x, -sea.y)
	return {"ship_pos": ship_at.round(), "ship_east": false, "boat_pos": water.round(), "boat_east": false, "shore": site["cell"],
		"player_at": (shore_c + inland * 20.0 + t * 8.0).round(), "sites": all_sites, "trees": tree_points, "cargo": true}

# --- Setup ------------------------------------------------------------------------------------------------------------------------------------------

func _ready() -> void:
	name = "Voyage"
	instance = self
	add_to_group("voyage")
	_host = get_parent()
	var preview: Variant = _host.get("intro_preview")
	first_landing = preview == true
	var restored: Variant = _host.get("vessel_state")
	if first_landing:
		sites = _host.get("intro_sites") if _host.get("intro_sites") != null else []
		trees = _host.get("intro_trees") if _host.get("intro_trees") != null else []
	elif restored is Dictionary and not (restored as Dictionary).is_empty():
		sites = restored.get("sites", [])
		trees = restored.get("trees", [])
	# (every art file is looked for now, so a missing one is said at once)
	for key in ART_FILES:
		art_path(key)
	_make_craft()
	if first_landing:
		cargo_state = Cargo.SHIP
		mode = Mode.SAILING
		ship.place(start_position())
		boat_state = Boat.STOWED
		_make_camera()
		_make_ui()
	elif restored is Dictionary and not (restored as Dictionary).is_empty():
		_restore(restored)
		_make_ui()
	_sync()
	_refresh(true)

func _exit_tree() -> void:
	if instance == self:
		instance = null
	for n in [_panel, _bar]:
		if is_instance_valid(n):
			n.queue_free()
	for c in [ship, boat]:
		if is_instance_valid(c):
			c.queue_free()

func _make_craft() -> void:
	ship = Craft.new()
	ship.name = "PlayerShip"
	ship.max_speed = SHIP_SPEED
	ship.half_w = 44.0
	ship.up = 12.0
	ship.down = 2.0
	ship.bob_amp = 1.0
	ship.bob_period = 3.4
	ship.add_to_group("player_vessels")
	_host.add_child(ship)
	ship.set_texture(SHIP_TEXTURE)
	boat = Craft.new()
	boat.name = "PlayerRowboat"
	boat.max_speed = SHIP_SPEED * ROWBOAT_SPEED_FACTOR
	boat.half_w = 14.0
	boat.up = 6.0
	boat.down = 1.0
	boat.bob_amp = 1.0
	boat.bob_period = 2.2
	boat.add_to_group("player_vessels")
	boat.is_boat = true
	_host.add_child(boat)
	_boat_look()
	boat.visible = false

func _make_camera() -> void:
	_camera = Camera2D.new()
	_camera.name = "VoyageCamera"
	_camera.position_smoothing_enabled = false
	# the sea is shown but never past the edge of the map (the same limits as the game's camera)
	_camera.limit_left = WaterMap.origin.x * WaterMap.TILE
	_camera.limit_top = WaterMap.origin.y * WaterMap.TILE
	_camera.limit_right = (WaterMap.origin.x + WaterMap.cols) * WaterMap.TILE
	_camera.limit_bottom = (WaterMap.origin.y + WaterMap.rows) * WaterMap.TILE
	add_child(_camera)
	_camera.make_current()

# The real world: the player ashore, the rowboat beached where he got off and the ship at anchor where he left it.
func _restore(s: Dictionary) -> void:
	mode = Mode.ASHORE
	cargo_state = Cargo.ASHORE
	ship.east = bool(s.get("ship_east", false))
	ship.place(Vector2(s["ship_pos"]))
	boat.east = bool(s.get("boat_east", false))
	boat.place(Vector2(s["boat_pos"]))
	boat_state = Boat.BEACHED
	_boat_look()

# --- The panel and the buttons -------------------------------------------------------------------------------------------------------------------------

func _label(kind: StringName, size_kind: String) -> Label:
	var l := Label.new()
	l.theme_type_variation = kind
	l.add_theme_font_size_override("font_size", Ui.font_size(size_kind))
	return l

func _button(text: String, action: Callable, tip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(0, Ui.px(38))
	b.tooltip_text = tip
	Ui.decorate_button(b)
	b.pressed.connect(action)
	return b

func _make_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "VoyagePanel"
	_panel.theme_type_variation = &"DarkPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Ui.menu_root.add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", Ui.px(3))
	_panel.add_child(box)
	_title = _label(&"HeadingLabel", "heading")
	box.add_child(_title)
	_site_label = _label(&"BrassLabel", "body")
	box.add_child(_site_label)
	for i in 5:
		var l: Label = _label(&"", "small")
		_fact_labels.append(l)
		box.add_child(l)
	_status = _label(&"", "small")
	_status.add_theme_color_override("font_color", Color(1.0, 0.62, 0.45))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = float(Ui.px(300))
	box.add_child(_status)
	_hint = _label(&"DimLabel", "small")
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.custom_minimum_size.x = float(Ui.px(300))
	box.add_child(_hint)
	_bar = HBoxContainer.new()
	_bar.name = "VoyageButtons"
	_bar.add_theme_constant_override("separation", Ui.px(6))
	Ui.menu_root.add_child(_bar)
	_buttons["anchor"] = _button("Drop anchor", toggle_anchor, "Drop or lift the anchor (Space)")
	_buttons["boat"] = _button("Board rowboat", board_rowboat, "Climb into the rowboat (E)")
	_buttons["act"] = _button("Get off", primary_action, "(E)")
	_buttons["ashore"] = _button("Go ashore", go_ashore, "Step onto the pier (Q)")
	for key in ["anchor", "boat", "act", "ashore"]:
		_bar.add_child(_buttons[key])

func _layout() -> void:
	if not is_instance_valid(_panel):
		return
	var screen: Vector2 = Ui.screen_size()
	_panel.reset_size()
	_panel.position = Ui.snap(Vector2(float(Ui.px(12)), float(Ui.px(12))))
	_bar.reset_size()
	# (in the real world the build palette is at the bottom: the buttons sit above it)
	var lift: float = float(Ui.px(14)) if first_landing else screen.y * 0.22
	_bar.position = Ui.snap(Vector2((screen.x - _bar.size.x) * 0.5, screen.y - _bar.size.y - lift))

# --- State and queries ----------------------------------------------------------------------------------------------------------------------------------

func afloat() -> bool:
	return mode != Mode.ASHORE

# The craft the player steers now (null when none).
func vessel() -> Craft:
	if mode == Mode.SAILING:
		return ship
	if mode == Mode.ROWING:
		return boat
	return null

# Where the player is, whichever he is on.
func player_point() -> Vector2:
	if mode == Mode.ROWING:
		return boat.pos
	return ship.pos

func _say(text: String) -> void:
	status_text = text
	_status_left = STATUS_SECONDS
	var hud: Node = _in_host("hud")
	if hud != null and not first_landing and text != "":
		hud.say(text)

func _say_once(key: String, text: String) -> void:
	if _said.has(key):
		return
	_said[key] = true
	hint_log.append(text)
	_say(text)

func _input_dir() -> Vector2:
	if test_dir != Vector2.INF:
		return test_dir
	var d := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		d.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		d.x += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		d.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		d.y += 1.0
	return d

# The nearest valid landing site to a point (px); {} when there is none.
func nearest_to(p: Vector2) -> Dictionary:
	return LandingSites.nearest(sites, p)

# --- The anchor ---------------------------------------------------------------------------------------------------------------------------------------------

# {"ok": bool, "text": why not} for dropping the anchor where the ship is now.
func anchor_check() -> Dictionary:
	if mode != Mode.SAILING:
		return {"ok": false, "text": ""}
	var land: float = land_distance_cells(ship.pos)
	if land < ANCHOR_MIN_LAND_CELLS:
		return {"ok": false, "text": TEXT_TOO_CLOSE}
	var site: Dictionary = nearest_to(ship.pos)
	if not site.is_empty() and ship.pos.distance_to(site["point"]) / TILE > ANCHOR_MAX_SITE_CELLS:
		return {"ok": false, "text": TEXT_TOO_FAR}
	return {"ok": true, "text": ""}

func toggle_anchor() -> void:
	if is_landing or get_tree().paused:
		return
	if mode == Mode.SAILING:
		drop_anchor()
	elif mode == Mode.ABOARD:
		lift_anchor()

func drop_anchor() -> bool:
	var r: Dictionary = anchor_check()
	if not bool(r["ok"]):
		_say(String(r["text"]))
		return false
	ship.vel = Vector2.ZERO
	mode = Mode.ABOARD
	if boat_state == Boat.STOWED:
		_tie_boat()
	_afterwards()
	return true

func lift_anchor() -> bool:
	if mode != Mode.ABOARD or not _glide.is_empty():
		return false
	if docked:
		# (undocking: the ship glides out along the berth's way before the player takes the helm)
		docked = false
		_glide = {"t": 0.0, "from": ship.pos, "to": berth_out(), "dock": false}
	mode = Mode.SAILING
	_afterwards()
	return true

# The boat lies alongside the ship (empty) while the anchor is down.
func _tie_boat() -> void:
	_boat_look()
	boat.place(_launch_spot())

# A free place on the water beside the ship for the boat: the side facing the nearest site first, then the others.
func _launch_spot() -> Vector2:
	var side: float = -1.0
	var site: Dictionary = nearest_to(ship.pos)
	if not site.is_empty() and (site["point"] as Vector2).x > ship.pos.x:
		side = 1.0
	var offsets: Array[Vector2] = [Vector2(side * 70.0, 6.0), Vector2(-side * 70.0, 6.0), Vector2(side * 70.0, 22.0), Vector2(-side * 70.0, 22.0), Vector2(0.0, 22.0), Vector2(side * 96.0, 6.0), Vector2(-side * 96.0, 6.0), Vector2(0.0, -14.0)]
	for o in offsets:
		if boat.is_clear(ship.pos + o):
			return ship.pos + o
	return ship.pos + Vector2(0.0, 22.0)

# --- The rowboat ---------------------------------------------------------------------------------------------------------------------------------------------

func can_board_rowboat() -> Dictionary:
	if mode != Mode.ABOARD:
		return {"ok": false, "text": ""}
	if boat_state == Boat.BEACHED:
		return {"ok": false, "text": "The rowboat is on the beach."}
	return {"ok": true, "text": ""}

# From the ship (anchor down): the rowboat appears at the ship with the player in it.
func board_rowboat() -> bool:
	if is_landing or get_tree().paused:
		return false
	var r: Dictionary = can_board_rowboat()
	if not bool(r["ok"]):
		_say(String(r["text"]))
		return false
	boat.east = ship.east
	boat.vel = Vector2.ZERO
	boat_state = Boat.AFLOAT
	mode = Mode.ROWING
	# the first time: the friend, the toolbox and the crate board with him (and only then: they are loaded once)
	if first_landing and cargo_state == Cargo.SHIP:
		cargo_state = Cargo.BOAT
		_say_once("cargo", "The friend climbs into the rowboat with you; the toolbox, the crate, the planks and the saw blade are loaded.")
	_afterwards()
	return true

# From the shore: the beached rowboat (the player is beside it).
func board_beached_boat() -> String:
	if mode != Mode.ASHORE or boat_state != Boat.BEACHED:
		return ""
	var player: Node2D = _player()
	if player == null or player.position.distance_to(boat.pos) > BOARD_BOAT_REACH + 28.0:
		return "Too far from the rowboat"
	if player.hands_occupied():
		return TEXT_HANDS
	boat.vel = Vector2.ZERO
	boat_state = Boat.AFLOAT
	mode = Mode.ROWING
	_afterwards()
	return ""

# Is the player ashore beside the beached boat (the interaction asks)?
func beached_boat_near(p: Vector2) -> bool:
	return mode == Mode.ASHORE and boat_state == Boat.BEACHED and boat.is_inside_tree() and p.distance_to(boat.pos) <= BOARD_BOAT_REACH + 28.0

func boat_near_ship() -> bool:
	var d: Vector2 = boat.pos - ship.pos
	return absf(d.x) <= BOARD_SHIP_DX and d.y >= -BOARD_SHIP_DY and d.y <= BOARD_SHIP_DY

# Rowing alongside the ship: climb aboard (the boat is tied alongside).
func board_ship() -> bool:
	if mode != Mode.ROWING:
		return false
	if not boat_near_ship():
		_say(TEXT_BOAT_FAR)
		return false
	boat.vel = Vector2.ZERO
	boat_state = Boat.STOWED
	mode = Mode.ABOARD
	_tie_boat()
	_afterwards()
	return true

# --- Getting off -----------------------------------------------------------------------------------------------------------------------------------------------

# Where to look for land from the boat's middle, by direction: its footprint's reach there and a few pixels more (it stops against a coast at its footprint).
const PROBES: Array = [[Vector2i(0, -1), 12.0], [Vector2i(0, 1), 8.0], [Vector2i(-1, 0), 20.0], [Vector2i(1, 0), 20.0]]

# What the rowing boat touches: {"ok": bool, "text": why not, "shore": the land cell, "site": the landing site (first landing), "at": where the player steps (px, on free ground)}.
func shore_check() -> Dictionary:
	var p: Vector2 = boat.pos
	var here: Vector2i = WaterMap.tile_of(p)
	var land: Array[Vector2i] = []
	for pr in PROBES:
		var c: Vector2i = WaterMap.tile_of(p + Vector2(pr[0]) * float(pr[1]))
		if c != here and not WaterMap.is_ocean(c) and not land.has(c):
			land.append(c)
	if land.is_empty():
		return {"ok": false, "text": TEXT_NO_SHORE}
	var rocky: bool = false
	var edge: bool = false
	var no_site: bool = false
	var no_room: bool = false
	for c in land:
		var kind: int = WaterMap.kind_at_tile(c)
		if kind != WaterMap.LAND:
			# (the creek is not a beach)
			rocky = true
			continue
		if WaterMap.is_mound_cell(c) or WaterMap.boulder_cells.has(c):
			rocky = true
			continue
		var site: Dictionary = {}
		if first_landing:
			site = _site_for_shore(c)
			if site.is_empty():
				no_site = true
				continue
		var spot: Vector2 = GroundPlacement.find_free_ground_near(get_tree(), (Vector2(c) + Vector2(0.5, 0.5)) * TILE, Vector2(14, 10), GroundPlacement.MAP, 56.0)
		if spot == Vector2.INF:
			# (no free ground near: at the map's edge that is the reason, else the ground is taken)
			if LandingSites.LAND_RECT.grow(-EDGE_MARGIN).has_point(c):
				no_room = true
			else:
				edge = true
			continue
		return {"ok": true, "text": "", "shore": c, "site": site, "at": spot}
	var why: String = TEXT_ROCKS if rocky else (TEXT_NO_SITE if no_site else (TEXT_NO_ROOM if no_room else (TEXT_EDGE if edge else TEXT_NO_SHORE)))
	return {"ok": false, "text": why}

# The valid landing site whose beach this shore cell is on (the first landing): the nearest anchor within SITE_REACH_CELLS.
func _site_for_shore(c: Vector2i) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = SITE_REACH_CELLS + 0.01
	for s in sites:
		var d: float = Vector2(c - (s["cell"] as Vector2i)).length()
		if d < best_d:
			best_d = d
			best = s
	return best

# E in the rowboat: get off at a valid shore.
func get_off() -> bool:
	if mode != Mode.ROWING or is_landing:
		return false
	var r: Dictionary = shore_check()
	if not bool(r["ok"]):
		_say(String(r["text"]))
		return false
	boat.vel = Vector2.ZERO
	boat_state = Boat.BEACHED
	if first_landing:
		is_landing = true
		var state: Dictionary = {"ship_pos": ship.pos.round(), "ship_east": ship.east, "boat_pos": boat.pos.round(), "boat_east": boat.east, "shore": r["shore"], "player_at": r["at"], "sites": sites, "trees": trees, "cargo": cargo_state == Cargo.BOAT}
		Ui.sfx("ui_click")
		landed.emit(r["site"], state)
		# (everything has come ashore: the beached rowboat is empty)
		cargo_state = Cargo.ASHORE
		_boat_look()
		return true
	_step_ashore(r["at"])
	return true

# The player walks again at `at`; the camera is his.
func _step_ashore(at: Vector2) -> void:
	mode = Mode.ASHORE
	var player: Node2D = _player()
	if player != null:
		player.position = at
	_show_player(true)
	_camera_to(player)
	_afterwards()

# --- The pier: the ship docks at its end ---------------------------------------------------------------------------------------------------------------------

# {"ok": bool, "text": ..., "pos": the ship's waterline origin in the berth, "east": which way it lies}.
func berth() -> Dictionary:
	var plan: Dictionary = WaterMap.dock_plan
	if plan.is_empty() or not bool(plan.get("ok", false)):
		return {"ok": false, "text": ""}
	var offset: Vector2 = plan.get("ship_offset", Vector2.ZERO)
	return {"ok": true, "text": "", "pos": (Vector2(plan["ship_origin"]) + offset).round(), "east": bool(plan["facing_east"]), "plan": plan}

func _ship_manager() -> Node:
	return get_tree().get_first_node_in_group("ship_manager")

# Is the berth taken by the scheduled ship (it is at the pier now)?
func supply_ship_in_berth() -> bool:
	var sm: Node = _ship_manager()
	return sm != null and sm.get("mode") == ShipManager.Mode.PIER and sm.get("state") != ShipManager.State.AWAY

# Is my own ship in the berth (the scheduled ships wait outside)?
func blocks_berth() -> bool:
	return docked

# The place on the berth's way a little way out from the berth (where an undocking ship glides to).
func berth_out() -> Vector2:
	var b: Dictionary = berth()
	if not bool(b["ok"]):
		return ship.pos
	var plan: Dictionary = b["plan"]
	var route: PackedVector2Array = plan["route"]
	if route.size() == 0:
		return ship.pos
	var offset: Vector2 = Vector2(plan["ship_origin"]) - route[route.size() - 1]
	var i: int = route.size() - 1
	while i > 0 and (route[i] + offset).distance_to(b["pos"]) < 110.0:
		i -= 1
	return (route[i] + offset).round()

func dock_check() -> Dictionary:
	if mode != Mode.SAILING or first_landing:
		return {"ok": false, "text": ""}
	var b: Dictionary = berth()
	if not bool(b["ok"]):
		return {"ok": false, "text": ""}
	if ship.pos.distance_to(b["pos"]) > DOCK_REACH:
		return {"ok": false, "text": ""}
	if supply_ship_in_berth():
		return {"ok": false, "text": TEXT_BUSY_BERTH}
	return {"ok": true, "text": ""}

func dock_ship() -> bool:
	var r: Dictionary = dock_check()
	if not bool(r["ok"]):
		if String(r["text"]) != "":
			_say(String(r["text"]))
		return false
	var b: Dictionary = berth()
	ship.vel = Vector2.ZERO
	_glide = {"t": 0.0, "from": ship.pos, "to": b["pos"], "east": bool(b["east"]), "dock": true}
	docked = true
	mode = Mode.ABOARD
	if boat_state == Boat.STOWED:
		boat.visible = false
	_afterwards()
	return true

# From the docked ship onto the pier's end.
func go_ashore() -> bool:
	if not docked or mode != Mode.ABOARD or not _glide.is_empty():
		return false
	var plan: Dictionary = WaterMap.dock_plan
	if plan.is_empty():
		return false
	_step_ashore((plan["board_point"] as Vector2).round())
	return true

func docked_ship_near(p: Vector2) -> bool:
	return docked and mode == Mode.ASHORE and _glide.is_empty() and p.distance_to(ship.pos) <= BOARD_DOCKED_REACH + 40.0

func board_docked_ship() -> String:
	if not docked or mode != Mode.ASHORE:
		return ""
	var player: Node2D = _player()
	if player != null and player.hands_occupied():
		return TEXT_HANDS
	mode = Mode.ABOARD
	_afterwards()
	return ""

# --- The player, the camera and the world ---------------------------------------------------------------------------------------------------------------------

# The node of a group that belongs to THIS world (the game has one; a test may have made several).
func _in_host(group: String) -> Node:
	if not is_inside_tree():
		return null
	for n in get_tree().get_nodes_in_group(group):
		if is_instance_valid(n) and n.get_parent() == _host:
			return n
	return get_tree().get_first_node_in_group(group)

func _player() -> Node2D:
	return _in_host("player") as Node2D

# The player is out of the world while he is afloat (nobody sees him, nothing sees him, he blocks nothing) and back in it when he walks.
func _show_player(on: bool) -> void:
	var player: Node2D = _player()
	if player == null or not is_instance_valid(player):
		return
	player.transitioning = not on
	player.visible = on
	if player.get("body_shape") != null:
		player.body_shape.set_deferred("disabled", not on)

func _camera_to(node: Node2D) -> void:
	var cam: Node = _in_host("main_camera")
	if cam != null and node != null and is_instance_valid(node):
		cam.target = node
		cam.snap()

# What every change of mode does: the visibility of the craft, the player and the camera, the panel.
func _afterwards() -> void:
	_sync()
	if not first_landing and mode != Mode.ASHORE:
		var craft: Node2D = ship if mode != Mode.ROWING else boat
		_show_player(false)
		_camera_to(craft)
		_said_afloat_hint()
	elif not first_landing:
		_show_player(true)
		_camera_to(_player())
	_refresh(true)
	mode_changed.emit()

# THE ONE PLACE that decides what the rowboat looks like, from the cargo and from whether the player is in it; the picture and any stand-in cargo change in the same call (no frame in between).
func _boat_look() -> void:
	var rowing: bool = boat_state == Boat.AFLOAT
	var path: String = ""
	var stand_in_cargo: bool = false
	if cargo_state == Cargo.BOAT:
		path = art_path("loaded")
		stand_in_cargo = path == ""
	if path == "":
		path = art_path("crew") if rowing else art_path("empty")
		# (no picture of an empty boat: the one with the player stands in)
		if path == "" and not rowing:
			path = art_path("crew")
	boat.set_texture(path)
	boat.set_cargo(stand_in_cargo)

func _sync() -> void:
	_boat_look()
	ship.visible = true
	boat.visible = boat_state == Boat.AFLOAT or boat_state == Boat.BEACHED or (boat_state == Boat.STOWED and mode == Mode.ABOARD)
	if is_instance_valid(_panel):
		_panel.visible = mode != Mode.ASHORE
		_bar.visible = mode != Mode.ASHORE
	if is_instance_valid(_camera):
		_camera.enabled = true

# Said once: he can go on afloat as long as he likes and nothing is forced.
func _said_afloat_hint() -> void:
	_say_once("afloat", "The settlement keeps working while you are afloat.")

func _night_hint() -> void:
	if first_landing or mode == Mode.ASHORE or _said.has("night"):
		return
	var clock: Node = get_tree().get_first_node_in_group("game_clock")
	if clock == null or not clock.has_method("is_night"):
		return
	if clock.is_night():
		_say_once("night", "Night has fallen: when you are ready, go ashore to rest. Nothing is forced.")

# --- Input and every frame -------------------------------------------------------------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if first_landing == false and mode == Mode.ASHORE:
		return
	if is_landing or not (event is InputEventKey and event.pressed and not event.echo) or event.ctrl_pressed or event.alt_pressed or get_tree().paused:
		return
	if not first_landing and Ui.any_panel_open():
		return
	var handled: bool = true
	match event.keycode:
		KEY_SPACE:
			toggle_anchor()
		KEY_E:
			primary_action()
		KEY_Q:
			go_ashore()
		_:
			handled = false
	if handled:
		get_viewport().set_input_as_handled()

# E: the one thing that fits where he is.
func primary_action() -> void:
	if is_landing or get_tree().paused:
		return
	match mode:
		Mode.SAILING:
			if bool(dock_check()["ok"]):
				dock_ship()
			else:
				var why: String = String(dock_check()["text"])
				_say(why if why != "" else "Drop anchor first (Space), then board the rowboat.")
		Mode.ABOARD:
			board_rowboat()
		Mode.ROWING:
			var r: Dictionary = shore_check()
			if bool(r["ok"]) or not boat_near_ship():
				get_off()
			else:
				board_ship()

func _process(delta: float) -> void:
	if is_landing:
		return
	if not _glide.is_empty():
		_glide_step(delta)
	match mode:
		Mode.SAILING:
			if _glide.is_empty():
				ship.step(delta, _input_dir())
		Mode.ROWING:
			boat.step(delta, _input_dir())
	if first_landing and is_instance_valid(_camera):
		var focus: Vector2 = (boat.pos + Vector2(0.0, -8.0)) if mode == Mode.ROWING else (ship.pos + Vector2(0.0, -28.0))
		_camera.global_position = focus.round()
	if _status_left > 0.0:
		_status_left -= delta
		if _status_left <= 0.0:
			status_text = ""
	_night_hint()
	_refresh(false)
	_layout()

# The ship glides into the berth (the berth's heading is taken at once: it lies as the scheduled ships do).
func _glide_step(delta: float) -> void:
	_glide["t"] = float(_glide["t"]) + delta
	var k: float = clampf(float(_glide["t"]) / DOCK_SECONDS, 0.0, 1.0)
	ship.pos = (_glide["from"] as Vector2).lerp(_glide["to"], smoothstep(0.0, 1.0, k))
	if k > 0.3 and _glide.has("east"):
		ship.east = bool(_glide["east"])
	ship._apply()
	if k >= 1.0:
		var docking: bool = bool(_glide.get("dock", false))
		_glide = {}
		if docking:
			_tie_boat_at_berth()

func _tie_boat_at_berth() -> void:
	if boat_state == Boat.STOWED:
		_tie_boat()
		boat.visible = true

# --- The panel's words --------------------------------------------------------------------------------------------------------------------------------------------

func _refresh(force: bool) -> void:
	if not is_instance_valid(_panel):
		return
	var from_point: Vector2 = player_point()
	nearest_site = nearest_to(from_point)
	var key: String = "none"
	if not nearest_site.is_empty():
		key = "%s|%s" % [str(nearest_site["cell"]), str(nearest_site["sea"])]
	if key != _shown_key or force:
		_shown_key = key
		queue_redraw()
		if nearest_site.is_empty():
			_site_label.text = "No good landing found"
			for l in _fact_labels:
				l.text = ""
				l.visible = false
		else:
			_site_label.text = "Nearest landing: the %s shore" % LandingSites.coast_word(nearest_site["sea"])
			var lines: Array[String] = LandingSites.facts_lines(LandingSites.facts(nearest_site, trees))
			for i in _fact_labels.size():
				_fact_labels[i].visible = i < lines.size()
				_fact_labels[i].text = lines[i] if i < lines.size() else ""
	_title.text = _title_text()
	_hint.text = _hint_text()
	var reason: String = status_text
	if reason == "":
		reason = _standing_reason()
	_status.text = reason
	_status.visible = reason != ""
	_refresh_buttons()

func _title_text() -> String:
	match mode:
		Mode.SAILING:
			return "Where will you land?   (at the helm)"
		Mode.ABOARD:
			return "The ship is docked" if docked else "The ship lies at anchor"
		Mode.ROWING:
			return "Rowing ashore"
	return ""

func _hint_text() -> String:
	match mode:
		Mode.SAILING:
			return "WASD / arrows: steer.  Space: drop anchor (3 to 12 cells from a flag)." + ("  E: dock at the pier." if bool(berth()["ok"]) else "")
		Mode.ABOARD:
			var load_text: String = " (the friend, the toolbox and a crate go with you)" if cargo_state == Cargo.SHIP and first_landing else ""
			return "Space: %s.  E: board the rowboat%s." % [("undock" if docked else "lift anchor"), load_text]
		Mode.ROWING:
			return "WASD / arrows: row.  E: get off at a beach, or board the ship when alongside."
	return ""

# What stands in the way of the action in reach, shown without a press (the anchor's and the shore's reasons).
func _standing_reason() -> String:
	match mode:
		Mode.SAILING:
			var r: Dictionary = anchor_check()
			return "" if bool(r["ok"]) else String(r["text"])
		Mode.ROWING:
			var s: Dictionary = shore_check()
			if bool(s["ok"]):
				return ""
			return "" if boat_near_ship() and String(s["text"]) == TEXT_NO_SHORE else String(s["text"])
	return ""

func _refresh_buttons() -> void:
	if _buttons.is_empty():
		return
	(_buttons["anchor"] as Button).visible = mode == Mode.SAILING or mode == Mode.ABOARD
	(_buttons["anchor"] as Button).text = ("Undock" if docked else "Lift anchor") if mode == Mode.ABOARD else "Drop anchor"
	(_buttons["boat"] as Button).visible = mode == Mode.ABOARD and boat_state != Boat.BEACHED
	var act: Button = _buttons["act"]
	match mode:
		Mode.SAILING:
			act.visible = bool(dock_check()["ok"])
			act.text = "Dock"
		Mode.ROWING:
			act.visible = true
			act.text = "Get off" if bool(shore_check()["ok"]) or not boat_near_ship() else "Board ship"
		_:
			act.visible = false
	(_buttons["ashore"] as Button).visible = docked and mode == Mode.ABOARD

# A little dot on every distinct site's shore and a flag on the nearest one (while he is on the water).
func _draw() -> void:
	if mode == Mode.ASHORE:
		return
	for s in LandingSites.distinct(sites):
		var p: Vector2 = (s["point"] as Vector2) + Vector2(s["sea"]) * 10.0
		draw_rect(Rect2(p - Vector2(1.0, 1.0), Vector2(3.0, 3.0)), Color(1.0, 0.97, 0.8, 0.85), true)
	if not nearest_site.is_empty():
		var q: Vector2 = ((nearest_site["point"] as Vector2) + Vector2(nearest_site["sea"]) * 10.0).round()
		draw_rect(Rect2(q + Vector2(0.0, -18.0), Vector2(2.0, 18.0)), Color(0.18, 0.12, 0.08), true)
		draw_rect(Rect2(q + Vector2(2.0, -18.0), Vector2(9.0, 6.0)), FLAG_COLOUR, true)
		draw_rect(Rect2(q + Vector2(2.0, -12.0), Vector2(5.0, 2.0)), FLAG_COLOUR, true)

# The words the panel shows now (for the self-check).
func panel_lines() -> Array[String]:
	var out: Array[String] = []
	for l in _fact_labels:
		if l.visible:
			out.append(l.text)
	return out

# --- Saving (the game has no vessel slot yet: this is the data it will store) ---------------------------------------------------------------------------

func save_state() -> Dictionary:
	return {"mode": int(mode), "boat": int(boat_state), "cargo": int(cargo_state), "docked": docked, "ship_pos": ship.pos, "ship_east": ship.east, "boat_pos": boat.pos, "boat_east": boat.east}

func load_state(d: Dictionary) -> void:
	ship.east = bool(d.get("ship_east", false))
	ship.place(Vector2(d.get("ship_pos", ship.pos)))
	boat.east = bool(d.get("boat_east", false))
	boat.place(Vector2(d.get("boat_pos", boat.pos)))
	boat_state = int(d.get("boat", int(Boat.BEACHED))) as Boat
	docked = bool(d.get("docked", false))
	mode = int(d.get("mode", int(Mode.ASHORE))) as Mode
	_afterwards()
