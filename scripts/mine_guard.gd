class_name MineGuard
extends Node

# DEBUG BUILDS ONLY: a watchdog for going down and up the mine. Every frame it
#  - compares the window mode with the one the game started in and says so ONCE if it ever differs (nothing in the game changes the window: if this prints, something outside did, or the
#    OS did: the text says what the mode was and whether the window has focus);
#  - times the frame, and while the player is underground or within GUARD_SECONDS of going down or coming up warns (once per event) about any frame longer than SLOW_MS (250 ms), with what
#    the player was doing;
#  - times the two calls that make the mine (the map and the room): over MAKE_MS (50 ms) is warned about.
# `slow_frames`, `mode_changed` and `longest_ms` are readable by the self-check and the bug-bash.

const SLOW_MS: float = 250.0
const MAKE_MS: float = 50.0
const GUARD_SECONDS: float = 5.0

var start_mode: int = -1
var mode_changed: bool = false
var slow_frames: int = 0
var longest_ms: float = 0.0
var watch_until: float = 0.0
var _now: float = 0.0
var _said_slow: bool = false
# The wall clock of the last frame (real time: `delta` is scaled by Engine.time_scale, which would make a normal frame look slow at a fast game speed).
var _last_usec: int = 0

func _ready() -> void:
	name = "MineGuard"
	add_to_group("mine_guard")
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -1000
	start_mode = DisplayServer.window_get_mode()

# The player has just gone down or come up: watch the next GUARD_SECONDS.
func watch() -> void:
	watch_until = _now + GUARD_SECONDS
	_said_slow = false

func _process(delta: float) -> void:
	_now += delta
	var mode: int = DisplayServer.window_get_mode()
	if mode != start_mode and not mode_changed:
		mode_changed = true
		var text: String = "MineGuard: the window mode changed from %d to %d (focused %s, minimized %s): nothing in the game does that" % [start_mode, mode, str(DisplayServer.window_is_focused()), str(mode == DisplayServer.WINDOW_MODE_MINIMIZED)]
		push_warning(text)
		print(text)
	var usec: int = Time.get_ticks_usec()
	var ms: float = float(usec - _last_usec) / 1000.0 if _last_usec > 0 else delta * 1000.0
	_last_usec = usec
	var player: Node = get_tree().get_first_node_in_group("player")
	var underground: bool = player != null and player.get("inside_building") is MineEntrance
	if not (underground or _now < watch_until):
		return
	longest_ms = maxf(longest_ms, ms)
	if ms > SLOW_MS:
		slow_frames += 1
		if not _said_slow:
			_said_slow = true
			var text2: String = "MineGuard: a frame took %.0f ms near the mine (underground %s, transitioning %s, player state %s)" % [ms, str(underground), str(player.get("transitioning")) if player != null else "?", str(player.get("state")) if player != null else "?"]
			push_warning(text2)
			print(text2)

# A call that made the mine took this long.
static func made(what: String, ms: float) -> void:
	if ms > MAKE_MS:
		var text: String = "MineGuard: %s took %.0f ms (more than %.0f ms)" % [what, ms, MAKE_MS]
		push_warning(text)
		print(text)
