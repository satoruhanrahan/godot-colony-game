# Colony game (Godot 4.7, Windows)

## Running the game: always quiet

The user works on this machine while sessions run. **Never launch a normal window or make a sound.** Every run uses `BB_HEADLESS=1` or `BB_QUIET=1`, through the launcher, which also keeps
the window off the screen and ends its processes:

    python tools/run_game.py check 2-35 37-57            # self-check worlds, 8 at a time
    python tools/run_game.py bugbash                     # all groups, 8 processes at a time
    python tools/run_game.py bugbash --scenarios 9 --state fresh [--landed]
    python tools/run_game.py scene res://path.tscn [--render]
    python tools/run_game.py import                      # after adding or changing scripts
    python tools/run_game.py ps

- `BB_HEADLESS=1` (default): `--headless`, for anything that only reads console output.
- `BB_QUIET=1`: only for what draws (self-check worlds 53 and 54, screenshots: `--render`). Add such a world or scenario to the lists at the top of `tools/run_game.py`.
- Do not start Godot directly, press play from tools (godot-ai `project_run`), or use `--write-movie` in a window. A bare `BB_QUIET=1` start without the launcher still steals the focus.
- World 53's items G11 and G12 compare with one-off fingerprints (env `BASE_ISLANDS`, `BASE_ART`) and print FAIL without them.
- In the report, say which mode each run used, and report any Godot process still running. Leave the user's editor (and anything it launched) alone.

## Saving: every new feature with state goes into the saver

The game is saved as its seed plus what changed (`scripts/world_saver.gd`; files in `scripts/save_files.gd`; see "Save system" in `tools/scale_test/REPORT.md`).

- **A new feature that has state must be added to the saver and covered by the round-trip test.** A new kind of world object: add it to `WorldSaver.KINDS` with a case in `object_state()` and in
  `_apply_state()` (and `_make_object()` when it needs values before it enters the tree). A new field of something already saved: add it to both sides. A new manager or static total: give it a part of its own,
  and put statics back in `reset_globals()`. A thing the seed makes: `WorldSaver.mark_generated()` in `GameStart`.
- Save only primary state. Rebuild derived data on load. Write what is half-done in its released form (no claims, no paths), so that save, load, save gives the same file.
- Add the situation to `scripts/save_check.gd` and run `python tools/run_game.py check 57` and `python tools/run_game.py bugbash --scenarios 13` (also `--state big`, `--landed`).
- A change of the format that old saves cannot be read with: raise `SaveFiles.SAVE_VERSION` and add `migrate_vN_to_vN+1`.
