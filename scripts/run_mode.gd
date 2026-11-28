extends RefCounted

# QUIET RUNS (test and tool runs; tools/run_game.py starts them). Chosen by environment variable, for that run only:
#   BB_HEADLESS=1  the run is started with --headless: no window, the Dummy audio driver. Nothing to do in the game.
#   BB_QUIET=1     a run that has to draw (screenshots, pixel checks): the master audio bus is muted before any sound can play, and the window is unfocusable, never on top and off the
#                  screen. (The launcher also starts it on a Windows desktop that is never shown: that is what keeps it from taking the focus while it opens.)
#   BB_HEADLESS=1 on a run that did get a window (started without --headless) is treated as BB_QUIET=1.
# With neither variable nothing here does anything: the game starts as it always has. Nothing is saved: the mute is the audio server's, gone with the process.
# AudioManager calls apply() first thing; it is the first thing in the game that could make a sound.

const OFF_SCREEN: Vector2i = Vector2i(-3000, -3000)

static func quiet() -> bool:
	if OS.get_environment("BB_QUIET") == "1":
		return true
	return OS.get_environment("BB_HEADLESS") == "1" and DisplayServer.get_name() != "headless"

static func apply(window: Window) -> void:
	if not quiet():
		return
	AudioServer.set_bus_mute(AudioServer.get_bus_index("Master"), true)
	if DisplayServer.get_name() != "headless":
		window.set_flag(Window.FLAG_NO_FOCUS, true)
		window.set_flag(Window.FLAG_ALWAYS_ON_TOP, false)
		window.position = OFF_SCREEN
	print("RUN MODE quiet: master bus muted, window unfocusable, not on top, off the screen")
