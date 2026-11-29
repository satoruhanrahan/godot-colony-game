class_name WalkRoute
extends RefCounted

# ONE WALKER'S WAY, KEPT UNTIL SOMETHING CHANGES (a colonist's, an eating trip's). The walker keeps his own list of waypoints and moves along it as he always did; this says
# when a new one is needed:
#   a) he is asked for another goal,
#   b) something has changed along what is left of the way (NavGrid versions; the water; digging, in the mine),
#   c) he has made no headway for STALLED seconds,
#   d) he is somewhere else than the way leads (a door took him, or he was moved), or the way was taken from him.
# Otherwise ask() hands back the way he is on. Planning is rationed (NavGrid.may_plan): who must wait keeps walking his old way, or, with none, stands.
# Whoever waits has not arrived, whatever is left of his old way.
# With BB_OLD_PATH=1 every ask() plans, as before.

const WaterMapLib = preload("res://scripts/water_map.gd")
const STALLED: float = 1.0
const OFF_THE_WAY: float = 2.0

var goal: Vector2 = Vector2.INF
var from: Vector2 = Vector2.INF       # where the way was planned from
var _way: Array[Vector2] = []         # the whole way as planned
var _compute: Callable                # (from) -> Array[Vector2]
var _stamp: int = -1
var _water: int = -1
var _mine_stamp: int = -1
var _checked: Vector3i = Vector3i(-1, -1, -1)
var _pending: bool = false
var _pending_goal: Vector2 = Vector2.INF
var standing: bool = false            # waiting for his first way to a goal: he does not move
var _best: float = INF
var _best_for: Vector2 = Vector2.INF
var _still: float = 0.0

static var planned: int = 0
static var arrived_asks: int = 0
static var kept: int = 0
static var why: Dictionary = {}

func _count(reason: String) -> void:
	why[reason] = int(why.get(reason, 0)) + 1

# Where along the planned way the waypoints left are its end: the index of the next one, or -1 when they are not.
func _place(left: Array) -> int:
	var at: int = _way.size() - left.size()
	if left.is_empty() or at < 0:
		return -1
	for i in left.size():
		if left[i] != _way[at + i]:
			return -1
	return at

func _mine_version(position: Vector2) -> int:
	var mine: MineInterior = MineInterior.at_point(position)
	return -1 if mine == null else mine.nav_version

# Why the way he is on will not do any more ("" = it will).
func _stale(position: Vector2, left: Array) -> String:
	var at: int = _place(left)
	if at < 0:
		return "no way"
	var leg_from: Vector2 = from if at == 0 else _way[at - 1]
	if Geometry2D.get_closest_point_to_segment(position, leg_from, left[0]).distance_to(position) > OFF_THE_WAY:
		return "moved off it"
	if _still > STALLED:
		return "no headway"
	if _water != WaterMapLib.version or _mine_stamp != _mine_version(position):
		return "ground changed"
	var grid: NavGrid = NavGrid.world()
	var now := Vector3i(grid.version, at, 0)
	if grid.version != _stamp and now != _checked:
		_checked = now
		if grid.changed_along(position, left, _stamp):
			return "way blocked or opened"
	return ""

func _plan(position: Vector2, point: Vector2, compute: Callable) -> Array[Vector2]:
	goal = point
	from = position
	_compute = compute
	_stamp = NavGrid.world().version
	_water = WaterMapLib.version
	_mine_stamp = _mine_version(position)
	_checked = Vector3i(-1, -1, -1)
	_pending = false
	standing = false
	_still = 0.0
	_best = INF
	planned += 1
	_way = compute.call(position)
	return _way.duplicate()

# The waypoints for walking to `point` from `position`, given those left of the way he is on; `compute(from)` plans one. `fresh` plans whatever.
func ask(owner: Object, position: Vector2, left: Array, point: Vector2, compute: Callable, fresh: bool = false) -> Array[Vector2]:
	if NavGrid.old_path:
		return compute.call(position)
	# (he is there already, as somebody at work at his spot is every frame: nothing to plan, and no turn taken)
	if position.distance_to(point) < 0.01:
		forget()
		arrived_asks += 1
		var here: Array[Vector2] = [point]
		return here
	var same_goal: bool = point == goal and not _pending
	var reason: String = "asked" if fresh else ("new goal" if not same_goal else _stale(position, left))
	if reason == "":
		kept += 1
		var out: Array[Vector2] = []
		out.assign(left)
		return out
	if NavGrid.may_plan(owner):
		_count(reason)
		return _plan(position, point, compute)
	# he waits his turn: on his old way if he has one, else standing
	var walking: bool = _place(left) >= 0 and not (_pending and standing)
	_pending = true
	_pending_goal = point
	_compute = compute
	standing = not walking
	var meanwhile: Array[Vector2] = []
	if walking:
		meanwhile.assign(left)
	else:
		meanwhile.append(point)
	return meanwhile

# Every step of a walk: the waypoints to go on with. Gives a walker who waited his way, and one whose way no longer holds a new one.
func keep(owner: Object, position: Vector2, left: Array[Vector2], delta: float) -> Array[Vector2]:
	if NavGrid.old_path:
		return left
	if _pending:
		# (a way taken from him while he waited, or replaced by hand, is not wanted any more)
		if left.is_empty() or (standing and (left.size() != 1 or left[0] != _pending_goal)) or (not standing and _place(left) < 0):
			_pending = false
			standing = false
		elif NavGrid.may_plan(owner):
			_count("waited")
			var served: Array[Vector2] = _plan(position, _pending_goal, _compute)
			# (no way after all, in the mine: this step is not an arrival; the walker's next ask() hears it)
			standing = served.is_empty()
			return served
		return left
	standing = false
	if _place(left) < 0:
		return left
	# headway towards the next point
	var d: float = position.distance_to(left[0])
	if left[0] != _best_for or d < _best - 0.5:
		_best_for = left[0]
		_best = d
		_still = 0.0
	else:
		_still += delta
	var reason: String = _stale(position, left)
	if reason != "":
		if NavGrid.may_plan(owner):
			_count(reason)
			return _plan(position, goal, _compute)
		_pending = true
		_pending_goal = goal
	return left

# He has taken the last point off his list: while his next way is still to come, he stands until it does.
func used_up(left: Array[Vector2]) -> Array[Vector2]:
	if _pending and left.is_empty():
		standing = true
		left.append(_pending_goal)
	return left

# Waiting for a way.
func waiting() -> bool:
	return _pending

func forget() -> void:
	goal = Vector2.INF
	_way = []
	_pending = false
	standing = false
