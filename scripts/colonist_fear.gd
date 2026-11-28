class_name ColonistFear
extends Node

# FRIGHTENED. The survivors' religion says setting foot on the spare land is a sin: whoever has just come ashore (the friend at the first 'Get off', every settler who steps off the
# gangplank or the rowboat) is too frightened to do anything for their first day. One of these hangs on every Colonist as `fear`.
#
#  - HOW LONG: FEAR_DURATION_DAYS game days, on the game clock from the moment they step ashore (ends_at is a point of GameClock.total_seconds()), so a night's sleep and the
#    sleep skip count towards it, and a paused game does not.
#  - WHAT THEY DO (ColonistOrderAI._fear_step): no jobs, no roles, no job board, no tools, nothing carried; they follow the player about FOLLOW_STOP_CELLS away, step aside when
#    the player comes up to them, never stop on a door, go into a house or the mine only as far as the door, and wait outside a work place. Eating and sleeping go on as ever.
#  - ORDERS are refused ("Jack is too scared to work today"): Colonist.refuse_if_scared is asked wherever an order, a role, a task or a stance is given.
#  - TALK: every FEAR_BUBBLE_MIN_SECONDS..FEAR_BUBBLE_MAX_SECONDS seconds of game time while awake and in sight they say one of data/fear_lines.json in a speech bubble (speech_bubbles.gd).
#  - THE END: stance Free again (their roles were never touched), a calmer line, and "Jack has calmed down".
#
# BB_NO_FEAR=1 in the environment switches the whole thing off. Debug builds: Ctrl+J calms everybody at once (colony.gd).

const FEAR_DURATION_DAYS: float = 1.0
# The speech bubbles: a Frightened colonist says a line every this many seconds of game time (a random value between the two).
const FEAR_BUBBLE_MIN_SECONDS: float = 24.0
const FEAR_BUBBLE_MAX_SECONDS: float = 45.0
# Following (cells of 32 px): they stop about this far from the player and set off again beyond the second distance.
const FOLLOW_STOP_CELLS: float = 2.0
const FOLLOW_START_CELLS: float = 2.6
# The player closer than this: they step back out of the way.
const GIVE_WAY_PX: float = 28.0
# The first line after stepping ashore comes sooner.
const FIRST_SAY_MIN: float = 1.0
const FIRST_SAY_MAX: float = 4.0
# A calmer line that cannot be said yet (asleep, out of sight) is kept this many seconds of game time.
const CALM_LINE_KEEP: float = 600.0
const LINES_PATH: String = "res://data/fear_lines.json"
const REFUSAL: String = "%s is too scared to work today"

signal started
signal calmed

var c: Node = null
var active: bool = false
# The game clock's total_seconds() at which it passes.
var ends_at: float = 0.0
var last_line: String = ""
# How many lines they have said while frightened, and the calmer one (for the self-check).
var lines_said: int = 0
var calm_said: String = ""
var _say_in: float = 0.0
var _calm_pending: float = 0.0

static var _data: Dictionary = {}

static func disabled() -> bool:
	return OS.get_environment("BB_NO_FEAR") == "1"

static func data() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LINES_PATH))
		_data = parsed if parsed is Dictionary else {}
		if _data.get("lines", []).is_empty():
			push_warning("No fear lines in %s" % LINES_PATH)
	return _data

static func lines() -> Array:
	return data().get("lines", ["I'm scared"])

static func calm_lines() -> Array:
	return data().get("calm_lines", ["Maybe it is not so bad..."])

func setup(colonist: Node) -> void:
	c = colonist
	name = "Fear"

# They step ashore (`seconds` < 0: the full FEAR_DURATION_DAYS; else what is left of it, from a saved game). False when fear is switched off.
func start(seconds: float = -1.0) -> bool:
	var clock: Node = c._game_clock()
	if disabled() or c.dead or clock == null:
		return false
	if seconds < 0.0:
		seconds = FEAR_DURATION_DAYS * clock.day_length
	ends_at = clock.total_seconds() + seconds
	active = true
	lines_said = 0
	calm_said = ""
	_calm_pending = 0.0
	_say_in = randf_range(FIRST_SAY_MIN, FIRST_SAY_MAX)
	c.orders_changed()
	c.order_ai.release_all(true)
	c.orders.set_stance(c.Orders.Stance.FREE, c.position)
	started.emit()
	return true

# Clock-seconds left (0 when calm).
func remaining() -> float:
	var clock: Node = c._game_clock()
	if not active or clock == null:
		return 0.0
	return maxf(0.0, ends_at - clock.total_seconds())

# "14 h left" (hours of the game day).
func left_text() -> String:
	var clock: Node = c._game_clock()
	var day: float = clock.day_length if clock != null else 600.0
	var hours: float = remaining() / maxf(1.0, day) * 24.0
	return "less than an hour left" if hours < 1.0 else "%d h left" % ceili(hours - 0.001)

# The fear passes: Free again, a calmer line, the message.
func calm() -> void:
	if not active:
		return
	active = false
	c.order_ai.release_all(false)
	c.orders.set_stance(c.Orders.Stance.FREE, c.position)
	if c.state == c.State.ORDERED:
		c._stand_still()
	_calm_pending = CALM_LINE_KEEP
	_try_calm_line()
	if c.colony != null and is_instance_valid(c.colony):
		c.colony.note_calmed(c)
	calmed.emit()

# Awake and where they can be seen.
func can_speak() -> bool:
	return not c.dead and c.visible and not c.is_asleep()

func _say(text: String) -> void:
	if c.colony != null and is_instance_valid(c.colony) and c.colony.bubbles != null:
		c.colony.bubbles.say(c, text)

# A random line, never the one said last.
func next_line() -> String:
	var pool: Array = lines().filter(func(l) -> bool: return String(l) != last_line)
	if pool.is_empty():
		pool = lines()
	return String(pool[randi() % pool.size()]) if not pool.is_empty() else ""

func _try_calm_line() -> void:
	if _calm_pending <= 0.0 or not can_speak():
		return
	_calm_pending = 0.0
	var pool: Array = calm_lines()
	if pool.is_empty():
		return
	calm_said = String(pool[randi() % pool.size()])
	_say(calm_said)

func _process(delta: float) -> void:
	if c == null or c.dead:
		active = false
		return
	if not active:
		if _calm_pending > 0.0:
			_calm_pending -= delta
			_try_calm_line()
		return
	if remaining() <= 0.0:
		calm()
		return
	if not can_speak():
		return
	_say_in -= delta
	if _say_in <= 0.0:
		_say_in = randf_range(FEAR_BUBBLE_MIN_SECONDS, FEAR_BUBBLE_MAX_SECONDS)
		last_line = next_line()
		lines_said += 1
		_say(last_line)
