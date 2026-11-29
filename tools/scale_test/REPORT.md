# Scale test: one continent, several settlements

Measured 28 November 2026 on the current working tree. No game code was changed; everything here lives in `tools/scale_test/`.

## The short version

- **Today's code holds 60 fps either on a map up to about 2x today's area with hardly anyone working, or with about 30 to 35 colonists on today's map; not both.** At 4x it is already below 60 fps with only the starting two people (55 fps); at 16x it runs at 18 fps standing still.
- **The graphics card is not the limit.** GPU time stays under 3.5 ms in every run. The limits are GDScript loops that visit the whole map or every object, many of them every frame.
- **The three worst:** walk planning round obstacles (it collects every obstacle on the map for each plan), per-frame whole-map water scans (29 ms a frame at 16x), and searches that are "every object, every time": job picking, marks, and finding free ground (one stall of 10 s).
- **Nothing in the game knows what a settlement is.** Jobs, storage, beds, food, tools, the ship, the pier, the mine and saving are all world-wide.

## How it was measured, and what that limits

- **Machine:** Windows 11, AMD Radeon integrated graphics, Godot 4.7.2, Compatibility renderer, one 1536 x 864 screen.
- **Build:** the editor executable, which runs the game as a **debug build** (including the game's debug guards). An exported release build should be faster; it was not measured.
- **Runs:** logic runs `BB_HEADLESS=1`. Drawing and colonist runs `BB_QUIET=1`: a window on a hidden desktop, vsync off, no desktop compositor, so on-screen numbers may differ a little.
- **Sizes:** 1x is the area a player gets today (38 x 38 cells: a 20 x 20 land square in a 9-cell ring of sea). Other sizes multiply the whole area and keep the 9-cell ring, so bigger maps are mostly land.
- **What I had to do to get bigger maps.** `IslandGen.build_island` accepts a land size, but the rest of the game does not: the 20 x 20 square and its 640 px edge are written as literals in many scripts. `make_copy.py` makes a throwaway copy of the project in the temp folder and substitutes 48 literals there (map rectangles, tree and loose-item scatter, landing search area, walk limits, where interiors and the mine are parked). Object counts that are fixed today (trees, boulders, clay, bushes, grass, loose stones) are multiplied by land area. The copy also adds timing wrappers (about 110 functions). The harness uses the fixed start, not the sailing intro.
- **Colonist runs** switch off tool fetching, fear and ship arrivals and keep hunger and energy full. Work is supplied around one settlement; in the 50+ runs about half the colonists were still idle after 20 s of warm-up, and idle colonists cost time too (they wander and look for work).
- **Spread between runs** is real: 100 colonists at 1x measured 121 ms a frame in one run and 97 ms in another. Read single numbers as about ±25% in the heavy cases. Frame samples are short when frames are slow (19 frames in the worst case).
- Not measured: an exported build, sound, the voyage intro, many rooms and interiors, the mine at large size, long play sessions.

## Part A. Scale measurements

### What the tables say

- **Generation is fine.** The island generator takes 19 ms at 1x and 333 ms at 16x. Building the live world is the slower part: about 1.5 s to add it plus 4.1 s in the first frames at 16x.
- **Memory is fine:** 110 MB at 1x, 143 MB at 16x.
- **Standing still at 16x costs 56 ms a frame.** About 30 ms of that is two per-frame scans of every cell for the water sounds, about 8 ms is drawing the water (one canvas item holding every water cell), and about 10 ms is the interaction system rebuilding its candidate list and searching for water near the player. Moving the camera costs the same as holding it still.
- **The routing grid is cheap, the walk path is not.** 1,000 long grid searches at 16x take 2.0 s (2 ms each). 1,000 of the walk paths colonists actually use take 8.5 s (8.5 ms each). Their cost grows with distance and with the number of obstacles anywhere on the map: the same short 5-cell path costs 0.3 ms with 18 obstacles and 1.2 ms with 644.
- **Saving is trivial in size, but does not exist.** `save_state()` covers colonists, the ship, workshops and the mine; buildings, trees and ground items are not saved and nothing writes a file. A whole-world snapshot would be about 420 KB at 16x (27 KB compressed). That is an estimate of the data only; loading it would also mean rebuilding the nodes.
- **The job board scales with the number of jobs, not the map.** At 1,000 open jobs one hauler or builder pick costs 13 to 34 ms; at 5,000 it costs 80 to 240 ms, for one colonist. Merely having 3,300 marked targets costs another 175 ms **every frame** to redraw the marks.

<!-- TABLES A START -->
### A1-A2. Map, generation and memory (headless)

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| map cells (total) | 38x38 | 54x54 | 76x76 | 107x107 | 152x152 |
| cells | 1,444 | 2,916 | 5,776 | 11,449 | 23,104 |
| land cells | 294 | 1,062 | 2,984 | 7,330 | 17,028 |
| trees | 11 | 35 | 91 | 214 | 485 |
| scene nodes | 722 | 1,027 | 1,677 | 2,977 | 5,860 |
| island generator alone, ms | 19.1 | 39.1 | 77.6 | 157 | 333 |
| build the whole world, ms (add to tree) | 632 | 934 | 753 | 964 | 1,462 |
| first 6 frames after it, ms | 222 | 281 | 399 | 1,042 | 4,113 |
| static memory added by the world, MB | 48.3 | 50.5 | 55.1 | 64.1 | 80.6 |
| static memory in use, MB | 110 | 113 | 117 | 126 | 143 |

### A3. Drawing (quiet window, 480 x 270 world shown at 2x, vsync off; the player stands at the settlement)

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| **camera still**: frame ms (mean) | 6.96 | 11.4 | 18.3 | 30.6 | 56.2 |
| camera still: frames per second | 144 | 88 | 55 | 33 | 18 |
| camera still: frame ms, 95th percentile | 8.15 | 12.6 | 26.0 | 42.6 | 77.3 |
| **camera moving**: frame ms (mean) | 7.31 | 11.7 | 18.7 | 30.3 | 56.0 |
| camera moving: frames per second | 137 | 86 | 54 | 33 | 18 |
| camera moving: frame ms, 95th percentile | 8.14 | 15.2 | 32.7 | 42.3 | 77.4 |
| **still, water layer's per-frame work off**: frame ms (mean) | 4.30 | 5.88 | 10.2 | 15.6 | 26.0 |
| still, water layer's per-frame work off: frames per second | 233 | 170 | 98 | 64 | 38 |
| still, water layer's per-frame work off: frame ms, 95th percentile | 4.67 | 6.01 | 9.51 | 16.8 | 34.1 |
| **still, water not drawn or updated**: frame ms (mean) | 2.67 | 3.77 | 6.37 | 9.84 | 18.4 |
| still, water not drawn or updated: frames per second | 374 | 265 | 157 | 102 | 54 |
| still, water not drawn or updated: frame ms, 95th percentile | 2.62 | 3.68 | 6.56 | 11.1 | 25.4 |
| render CPU ms (still) | 0.980 | 1.69 | 2.73 | 4.31 | 6.70 |
| render GPU ms (still) | 0.190 | 0.240 | 0.350 | 0.430 | 0.840 |
| draw calls (still) | 506 | 788 | 1,300 | 1,899 | 2,835 |
| video memory, MB | 30.4 | 46.7 | 52.8 | 40.6 | 30.4 |
| `water_layer._ocean_ambient` ms per frame | 2.10 | 2.84 | 5.04 | 9.24 | 17.4 |
| `water_layer._ambient` ms per frame | 1.01 | 1.92 | 2.97 | 5.60 | 11.1 |
| `water_layer._draw` ms per frame | 0.036 | 0.089 | 0.229 | 0.591 | 1.84 |
| `interaction._process` ms per frame | 0.587 | 1.28 | 2.78 | 5.65 | 10.3 |
| `hover_names._process` ms per frame | 0.315 | 0.465 | 0.709 | 0.793 | 1.50 |
| `tree_blocker._process` ms per frame | 0.017 | 0.044 | 0.121 | 0.285 | 0.656 |

### A4. Pathfinding (headless). Times are for the whole batch, in ms

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| routing grid points (16 px) | 5,776 | 11,664 | 23,104 | 45,796 | 92,416 |
| routing grid build, ms | 4.18 | 7.51 | 16.3 | 30.8 | 60.8 |
| obstacle rectangles | 18 | 49 | 128 | 283 | 644 |
| long query: mean straight distance, cells | 16.7 | 30.6 | 50.0 | 77.8 | 118 |
| short query: mean straight distance, cells | 5.00 | 5.10 | 5.40 | 5.40 | 5.40 |
| short, grid search (A*), 1 | 0.029 | 0.295 | 0.034 | 0.039 | 0.049 |
| short, grid search (A*), 10 | 0.068 | 0.076 | 0.081 | 0.089 | 0.096 |
| short, grid search (A*), 100 | 0.593 | 0.629 | 0.779 | 0.671 | 1.06 |
| short, grid search (A*), 1000 | 5.59 | 6.19 | 5.86 | 6.15 | 6.39 |
| short, colonist walk path, 1 | 0.339 | 0.272 | 0.582 | 1.31 | 1.50 |
| short, colonist walk path, 10 | 3.04 | 3.09 | 6.59 | 7.55 | 14.4 |
| short, colonist walk path, 100 | 29.9 | 32.8 | 45.3 | 71.1 | 121 |
| short, colonist walk path, 1000 | 296 | 321 | 494 | 699 | 1,222 |
| short walk paths that still cross an obstacle | 0 of 100 | 0 of 100 | 0 of 100 | 0 of 100 | 0 of 100 |
| long, grid search (A*), 1 | 0.033 | 0.122 | 0.227 | 0.720 | 3.73 |
| long, grid search (A*), 10 | 0.147 | 0.721 | 2.02 | 6.64 | 18.2 |
| long, grid search (A*), 100 | 1.08 | 6.65 | 23.5 | 60.2 | 205 |
| long, grid search (A*), 1000 | 10.2 | 68.7 | 240 | 703 | 2,009 |
| long, colonist walk path, 1 | 0.916 | 1.30 | 2.87 | 4.90 | 10.1 |
| long, colonist walk path, 10 | 8.54 | 16.5 | 27.8 | 47.9 | 80.7 |
| long, colonist walk path, 100 | 88.4 | 150 | 280 | 465 | 833 |
| long, colonist walk path, 1000 | 933 | 1,546 | 2,801 | 4,816 | 8,458 |
| long walk paths that still cross an obstacle | 0 of 100 | 0 of 100 | 0 of 100 | 0 of 100 | 0 of 100 |

Where a batch took over 30 s it was stopped and the time scaled up from the queries done.

### A5. Whole-map passes (headless), ms for one call

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| collect all obstacle rects (every replan) | 0.015 | 0.036 | 0.083 | 0.193 | 0.466 |
| dock planner (placement search) | 4.74 | 15.1 | 44.2 | 108 | 255 |
| find fresh water for a job | 0.161 | 0.211 | 0.222 | 0.222 | 0.212 |
| fit scene things to the island | 0.346 | 0.819 | 1.50 | 2.64 | 4.87 |
| island: boulder placement | 5.71 | 10.7 | 22.3 | 48.1 | 91.1 |
| island: clay placement | 0.211 | 0.361 | 0.410 | 0.472 | 0.646 |
| island: mound placement | 5.87 | 11.3 | 24.3 | 49.2 | 96.7 |
| island: ocean distance (BFS from land) | 1.68 | 3.04 | 5.61 | 13.0 | 23.7 |
| island: one connected land (flood) | 0.438 | 1.50 | 3.93 | 12.2 | 22.2 |
| island: sea reaching the edge (flood) | 1.44 | 2.45 | 3.45 | 5.80 | 8.06 |
| island: stream carving | 3.06 | 6.75 | 14.0 | 33.9 | 67.0 |
| landing sites search | 3.32 | 11.1 | 26.4 | 57.1 | 119 |
| nearest fresh/any water (called every frame) | 0.662 | 1.33 | 2.85 | 7.83 | 11.1 |
| nearest ocean (called every frame) | 1.41 | 2.96 | 5.13 | 9.08 | 17.2 |
| one free-ground search | 0.064 | 0.170 | 0.463 | 0.552 | 2.56 |
| one placement check (rect_blocked) | 0.013 | 0.034 | 0.079 | 0.174 | 0.426 |
| reachability flood of the whole map | 5.01 | 18.0 | 77.2 | 301 | 1,350 |
| routing grid build (AStarGrid2D) | 3.75 | 7.61 | 15.7 | 32.6 | 60.2 |
| tree scatter (placement) | 6.19 | 5.48 | 6.74 | 31.1 | 99.0 |
| water layer: ocean depth levels | 4.47 | 7.44 | 12.2 | 21.7 | 33.7 |
| water layer: shore pieces | 2.56 | 4.78 | 8.94 | 16.2 | 26.1 |
| whole-map generate (WaterMap.generate) | 24.2 | 47.9 | 95.5 | 189 | 387 |

There is no whole-map lighting pass on the surface (day and night is one tint over the canvas); the mine's lighting works on its own fixed 48 x 32 map.

### A6. Saving (headless, 20 colonists). The game has no save file yet

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| today's `save_state()`, ms | 0.187 | 0.185 | 0.173 | 0.200 | 0.216 |
| to JSON, ms | 0.316 | 0.342 | 0.346 | 0.367 | 0.350 |
| JSON size, KB | 8.81 | 9.43 | 9.39 | 9.40 | 9.37 |
| binary size, KB | 13.8 | 15.1 | 15.1 | 15.1 | 15.1 |
| write file, ms | 0.984 | 1.04 | 0.642 | 0.722 | 0.651 |
| read and parse, ms | 0.653 | 0.774 | 0.885 | 0.913 | 0.562 |
| `load_state()`, ms | 52.6 | 69.5 | 67.3 | 76.5 | 90.8 |
| *estimate, whole world*: things recorded | 76.0 | 214 | 510 | 1,144 | 2,559 |
| *estimate*: gather, ms | 0.155 | 0.379 | 1.03 | 2.32 | 5.88 |
| *estimate*: to binary, ms | 0.104 | 0.280 | 0.611 | 1.56 | 3.70 |
| *estimate*: binary size, KB | 13.2 | 36.0 | 84.6 | 188 | 419 |
| *estimate*: compressed, KB | 1.20 | 2.50 | 5.50 | 12.3 | 27.2 |
| *estimate*: JSON size, KB | 10.7 | 26.8 | 60.8 | 133 | 291 |
| *estimate*: to JSON, ms | 0.592 | 1.26 | 2.82 | 5.91 | 13.4 |
| *estimate*: parse binary, ms | 0.135 | 0.350 | 1.04 | 2.43 | 5.88 |

### A7. Job board: one `pick_for()` for one colonist, median ms (headless)


**0 open jobs** (a third trees, a third table blueprints, a third plank piles and large stones)

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| nothing to do | 0.006 | 0.006 | 0.006 | 0.006 | 0.006 |
| lumberjack role | 0.027 | 0.049 | 0.091 | 0.166 | 0.344 |
| hauler role | 0.121 | 0.188 | 0.363 | 0.657 | 1.40 |
| builder role | 0.027 | 0.028 | 0.030 | 0.028 | 0.028 |
| chop task | 0.011 | 0.014 | 0.011 | 0.011 | 0.011 |
| build task | 0.011 | 0.014 | 0.011 | 0.011 | 0.011 |
| frame ms with the jobs standing (headless) | 7.32 | 6.82 | 11.1 | 21.7 | 42.7 |
| frame ms with them marked for a task | 7.20 | 6.94 | 10.7 | 22.2 | 42.7 |

**100 open jobs** (a third trees, a third table blueprints, a third plank piles and large stones)

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| nothing to do | 0.010 | 0.006 | 0.006 | 0.006 | 0.006 |
| lumberjack role | 0.110 | 0.078 | 0.107 | 0.186 | 0.373 |
| hauler role | 1.48 | 5.64 | 1.64 | 1.52 | 2.40 |
| builder role | 1.31 | 0.870 | 0.801 | 0.912 | 0.928 |
| chop task | 0.271 | 0.183 | 0.176 | 0.163 | 0.169 |
| build task | 1.11 | 0.794 | 0.714 | 0.657 | 0.748 |
| frame ms with the jobs standing (headless) | 6.80 | 7.03 | 11.9 | 22.0 | 44.3 |
| frame ms with them marked for a task | 7.52 | 7.68 | 12.6 | 22.7 | 45.2 |

**1000 open jobs** (a third trees, a third table blueprints, a third plank piles and large stones)

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| nothing to do | 0.006 | 0.006 | 0.006 | 0.006 | 0.006 |
| lumberjack role | 0.575 | 0.415 | 0.319 | 0.395 | 0.559 |
| hauler role | 13.8 | 17.9 | 34.1 | 15.4 | 22.2 |
| builder role | 13.2 | 13.5 | 15.3 | 15.1 | 13.6 |
| chop task | 2.38 | 2.44 | 2.45 | 2.41 | 2.47 |
| build task | 12.8 | 12.3 | 12.2 | 13.0 | 12.6 |
| frame ms with the jobs standing (headless) | 15.3 | 17.8 | 24.8 | 34.1 | 56.5 |
| frame ms with them marked for a task | 26.1 | 29.6 | 35.4 | 45.7 | 67.6 |

**5000 open jobs** (a third trees, a third table blueprints, a third plank piles and large stones)

| Measure | 1x | 2x | 4x | 8x | 16x |
|---|--:|--:|--:|--:|--:|
| nothing to do | 0.007 | 0.006 | 0.006 | 0.006 | 0.006 |
| lumberjack role | 3.30 | 1.88 | 1.49 | 1.35 | 1.45 |
| hauler role | 135 | 109 | 238 | 140 | 169 |
| builder role | 105 | 105 | 112 | 102 | 106 |
| chop task | 15.1 | 15.7 | 15.8 | 15.0 | 15.7 |
| build task | 79.6 | 83.0 | 80.0 | 84.1 | 81.8 |
| frame ms with the jobs standing (headless) | 75.0 | 71.1 | 80.6 | 90.3 | 112 |
| frame ms with them marked for a task | 253 | 254 | 265 | 280 | 298 |
<!-- TABLES A END -->

## Part B. Colonist scaling

### Answers

- **Where 60 fps ends (1x map):** between 30 colonists (14.5 ms, 69 fps) and 50 (36.9 ms, 27 fps). Call it **30 to 35 colonists**. At 4x and larger the map alone is already below 60 fps; 2x was not run with colonists.
- **Largest map that runs:** all five run; 16x is the largest tested, and it **never reaches 60 fps**, not even with 5 colonists (16 fps), because of the map-size costs above. From 100 colonists upward it is not playable at any size (8 fps at 1x, 2 fps at 16x).
- **What dominates:** **walk planning.** In the detailed 100-colonist runs it is 51 of 75 ms of colonist time at 1x and 154 of 206 ms at 16x. At 200 colonists on 16x, **job search** (373 ms a frame) overtakes it. The other large cost is **finding free ground** for the branches a felled tree drops (inside `tree._process`): 140 ms a frame at 16x with 100 colonists, and the 10-second worst frame (200 colonists, 1x) is this, as tree processing totalled 10 s over that run's 44 frames. Animation (under 2 ms), y-sort (about 1 ms) and the GPU are minor. UI costs 1 to 14 ms at 1x and about 13 to 27 ms at 16x.
- **Cost per colonist per frame** rises with the count (0.11 ms at 20, 0.31 at 50, 1.9 at 200 on 1x). It is not linear: each walker replans every 0.5 s and each idle colonist searches for work every 0.6 s, so once frames are slower than that, every colonist does both every frame, and the work they create adds obstacles that make planning slower.

### Detailed attribution, 100 colonists (separate runs with extra timing points)

| ms per frame | 1x (frame 97 ms) | 16x (frame 426 ms, median 283) |
|---|--:|--:|
| colonist update, all colonists | 75 | 206 |
| of it: walk planning | 51 | 154 |
| of it: looking for work | 7 | 28 |
| of it: choosing a wander spot | 2 | 7 |
| of it: everything else | 15 | 17 |
| trees dropping branches (free-ground search) | under 5 | 140 |
| water sounds and drawing | 2 | 29 |
| interaction prompts | 4 | 14 |

(Raw data: `results/detail_*.json`.)

<!-- TABLES B START -->
### Colonists (quiet window, mixed roles, one settlement)


**1x map**

| 1x map | 5 col. | 20 col. | 50 col. | 100 col. | 200 col. |
|---|--:|--:|--:|--:|--:|
| frame ms, mean | 8.97 | 12.7 | 36.9 | 121 | 649 |
| frame ms, median | 7.72 | 10.8 | 32.0 | 123 | 438 |
| frame ms, 95th percentile | 9.33 | 16.6 | 56.1 | 222 | 795 |
| frame ms, worst | 78.5 | 71.5 | 476 | 365 | 10,343 |
| frames per second | 112 | 79 | 27 | 8 | 2 |
| colonist update (all), ms per frame | 0.690 | 2.26 | 15.4 | 98.7 | 378 |
| colonist update **per colonist** per frame, ms | 0.138 | 0.113 | 0.308 | 0.987 | 1.89 |
| of it: job search (`pick_for`), ms per frame | 0.000 | 0.048 | 1.50 | 8.90 | 76.6 |
| of it: walk planning (`_path_to`), ms per frame | 0.000 | 0.211 | 6.34 | 74.0 | 244 |
| of it: obstacle collection inside that, ms per frame | 0.000 | 0.000 | 1.38 | 6.13 | 81.9 |
| of it: order AI other than the two above | 0.451 | 0.985 | 2.03 | 0.000 | 0.000 |
| of it: colonist code outside the order AI | 0.239 | 1.02 | 5.52 | 19.7 | 107 |
| animation (`character_animator.pose`), ms per frame | 0.037 | 0.122 | 0.379 | 0.623 | 1.40 |
| UI: marks, bars, overlays, hover, prompts, ms per frame | 1.35 | 2.30 | 5.94 | 7.25 | 14.3 |
| debug-build guards, ms per frame | 0.098 | 0.164 | 0.508 | 0.539 | 1.14 |
| water layer (map size, not colonists), ms per frame | 2.88 | 2.65 | 2.84 | 2.45 | 2.69 |
| render CPU ms (includes y-sort) | 1.13 | 1.31 | 2.72 | 2.73 | 4.15 |
| render CPU ms with y-sort off | 1.11 | 1.26 | 2.57 | 1.92 | 3.05 |
| render GPU ms | 0.240 | 0.270 | 0.200 | 0.470 | 1.03 |
| frames per second, debug guards off | 112 | 79 | 27 | 3 | 3 |

What they were doing after the warm-up: 5: ORDERED 5; jobs Bringing 1, Carrying 1, Delimbing 1, Grinding 1, Tilling 1 | 20: IDLE 5, ORDERED 14, WALKING 1; jobs (no job) 6, Carrying 3, Delimbing 3, Fetching 3, Grinding 2, Building 1 | 50: IDLE 19, ORDERED 29, WALKING 2; jobs (no job) 21, Delimbing 7, Fetching 6, Tilling 4, Carrying 3, Grinding 3 | 100: FOLLOWING 1, IDLE 41, ORDERED 52, WALKING 6; jobs (no job) 48, Fetching 18, Delimbing 13, Carrying 8, Bringing 6, Grinding 6 | 200: FOLLOWING 1, IDLE 106, ORDERED 86, WALKING 7; jobs (no job) 114, Fetching 27, Chopping 25, Carrying 17, Grinding 11, Hammering 4

**16x map**

| 16x map | 5 col. | 20 col. | 50 col. | 100 col. | 200 col. |
|---|--:|--:|--:|--:|--:|
| frame ms, mean | 63.9 | 80.4 | 129 | 530 | 1,066 |
| frame ms, median | 60.4 | 75.2 | 112 | 320 | 717 |
| frame ms, 95th percentile | 85.0 | 112 | 227 | 2,310 | 2,695 |
| frame ms, worst | 108 | 206 | 275 | 3,042 | 2,695 |
| frames per second | 16 | 12 | 8 | 2 | 1 |
| colonist update (all), ms per frame | 2.88 | 15.9 | 58.9 | 234 | 966 |
| colonist update **per colonist** per frame, ms | 0.576 | 0.794 | 1.18 | 2.34 | 4.83 |
| of it: job search (`pick_for`), ms per frame | 0.342 | 2.42 | 8.46 | 30.8 | 373 |
| of it: walk planning (`_path_to`), ms per frame | 1.10 | 9.52 | 27.4 | 178 | 324 |
| of it: obstacle collection inside that, ms per frame | 0.498 | 1.82 | 5.56 | 54.7 | 69.6 |
| of it: order AI other than the two above | 1.06 | 2.12 | 14.5 | 0.000 | 0.000 |
| of it: colonist code outside the order AI | 0.382 | 1.82 | 8.56 | 40.4 | 424 |
| animation (`character_animator.pose`), ms per frame | 0.068 | 0.159 | 0.355 | 0.767 | 1.72 |
| UI: marks, bars, overlays, hover, prompts, ms per frame | 12.8 | 13.9 | 16.3 | 18.8 | 26.9 |
| debug-build guards, ms per frame | 0.776 | 0.868 | 1.05 | 1.36 | 1.84 |
| water layer (map size, not colonists), ms per frame | 30.1 | 29.7 | 29.1 | 29.3 | 32.1 |
| render CPU ms (includes y-sort) | 7.25 | 7.34 | 7.85 | 8.67 | 9.28 |
| render CPU ms with y-sort off | 6.55 | 6.55 | 7.14 | 7.47 | 7.97 |
| render GPU ms | 1.09 | 1.39 | 1.51 | 1.68 | 3.47 |
| frames per second, debug guards off | 15 | 13 | 8 | 3 | 1 |

What they were doing after the warm-up: 5: ORDERED 5; jobs Fetching 2, Delimbing 1, Grinding 1, Tilling 1 | 20: IDLE 6, ORDERED 14; jobs (no job) 7, Delimbing 3, Tilling 3, Bringing 2, Carrying 2, Grinding 2 | 50: IDLE 19, ORDERED 29, WALKING 2; jobs (no job) 21, Delimbing 7, Fetching 7, Bringing 4, Grinding 3, Tilling 3 | 100: FOLLOWING 2, IDLE 36, ORDERED 58, WALKING 4; jobs (no job) 42, Fetching 21, Chopping 13, Carrying 9, Grinding 6, Bringing 4 | 200: FOLLOWING 2, IDLE 110, ORDERED 86, WALKING 2; jobs (no job) 115, Chopping 25, Carrying 18, Fetching 18, Bringing 11, Grinding 11

### Runs with errors or without a result

None.
<!-- TABLES B END -->

## Part C. Single-settlement assumptions

Difficulty: **easy** = a lookup gains a settlement filter; **medium** = state moves into a settlement object and several callers change; **hard** = design work, or something the whole game relies on.

### World, map and start

| # | Where | Assumption | Difficulty |
|---|---|---|---|
| 1 | `water_map.gd:42-77` | One world as static variables: tiles, sea distance, pier cells, dock plan, landing site, mounds, boulders, clay, routing grid. Everything reads them globally. | hard |
| 2 | `island_gen.gd:42`, `landing_sites.gd:31`, `water_map.gd:30`, `ground_placement.gd:18`, `main_character.gd:33` and about 40 more | The land is a 20 x 20 square, 640 px wide, written as literals and `map_rect` exports. | medium |
| 3 | `water_map.gd:124` `landing_point()`, `:72` `landing_site` | One place "where the settlement landed". | medium |
| 4 | `game_start.gd:227-300, 536-545` | The start moves the scene's named nodes (`Cabin`, `PitSaw`, `PlankYard`, `LandingPoint`, `MainCharacter`) to one site and protects it in the generator. | medium |
| 5 | `colony.gd:143, 328-367`, `colonist.gd:85, 1261` | Colonists come from and return to one `LandingPoint`; arrivals walk from the ship's one landing spot. | medium |
| 6 | `game_start.gd:495` `_keep_the_tools()` | One of each tool exists in the world; a missing one is respawned beside the player. | easy |
| 7 | `game_start.gd:468` `supplies_locked()` | One global "first pit saw is built" gate. | easy |
| 8 | `building_interior.gd:21`, `mine_interior.gd:33` | Interiors and the mine live in the same coordinate space, parked right of the map at fixed offsets. | medium |
| 9 | `camera_follow.gd` (limits set by `game_start.gd:512`) | The camera is limited to the one map. | easy |

### Jobs, claims and logistics

| # | Where | Assumption | Difficulty |
|---|---|---|---|
| 10 | `colony.gd:105, 136` | One `JobBoard` and one shared "Anyone" task list for every colonist. | medium |
| 11 | `work_jobs.gd:1623-2016`, `farm_jobs.gd:195`, `cook_jobs.gd:159`, `smith_jobs.gd:91`, `mine_jobs.gd:115` | Each pick scans every object of a kind in the world and sorts by distance. Only the Lumberjack has a radius (`ROLE_RADIUS_PX`, 240 px, `work_jobs.gd:27`). | medium |
| 12 | `logistics.gd:49-151` | "Nearest storage / crate / pile / loose log" over the whole world (`storages`, `crates`, `plank_piles`, `sawmills`, `trees`, `ground_items`). A colonist would walk to another settlement for planks. | medium |
| 13 | `logistics.gd:184` `blueprints()` | Every unfinished building anywhere is a Builder's work. | easy |
| 14 | `plot_manager.gd:35, 46` | One farm manager and one set of farm cells. | medium |
| 15 | `designation_mode.gd:759` and the task lists | Marks belong to colonists or "Anyone", with no place; all are drawn every frame. | medium |
| 16 | Claims (`try_claim` on trees, buildings, items; `claimed_by`, reservation metadata) | Per object, so they carry over; the loops that sweep them are global. | easy |
| 17 | `item_ledger.gd`, static totals in `forge.gd`, `bloomery.gd`, `charcoal_burn.gd`, `clay_deposit.gd`, `large_stone.gd`, `mine_interior.gd:108`, `water_map.gd:251` | World-wide production counters (used by tests). | easy |

### Tools, stores and one-of-a-kind things

| # | Where | Assumption | Difficulty |
|---|---|---|---|
| 18 | `game_start.gd:616-640` `toolbox`, `start_crate` | One starting toolbox and crate, held as single references. | easy |
| 19 | `colonist_tools.gd:66-150`, `logistics.gd:308`, `forge.gd:252, 528`, `farm_jobs.gd:77-172`, `smith_jobs.gd:57`, `ship_manager.gd:854` | Tools come from and go to any toolbox in the world; the ship delivers into any. | medium |
| 20 | `pier.gd:58-71` | "There is already a pier": one in the world. | easy (rule); medium with the ship |
| 21 | `mine_site.gd:35-49`, `mine_interior.gd:156` `instance`, `mine_jobs.gd`, `colonist_tools.gd` | One mine: one entrance, one underground map as a static, "the first mine entrance" used everywhere. | medium |
| 22 | `unlocks.gd`, `unlock_manager.gd` | Unlocks are global. Probably right for a campaign; decide on purpose. | easy |

### People: homes, food, sleep

| # | Where | Assumption | Difficulty |
|---|---|---|---|
| 23 | `colony.gd:81` `colonists` | One list of all colonists; every system loops over it or the `colonists` group. | medium |
| 24 | `colony.gd:442-485` | A free bed anywhere goes to the longest-waiting colonist anywhere. | easy |
| 25 | `colonist.gd:87` `home`, `bed_finder.gd:32` | Home is a building with no settlement; beds are searched world-wide. | easy |
| 26 | `eat_trip.gd:273, 320, 475` | Food is any crate or bush in the world: a hungry colonist can set off across the continent. | medium |
| 27 | `colonist.gd:1266`, `colony.gd:264` | Free colonists follow the player wherever the player is. | easy |
| 28 | `colonist.gd:581` `_schedule_tick`, `sleep_skip.gd:141`, `game_clock.gd:127` | One clock; the player's sleep skips time for the whole world and puts every colonist to bed. | hard (with abstracted settlements) |
| 29 | `colonist_fear.gd`, `speech_bubbles.gd` | Fear is "setting foot on this land" once, near the player. | easy |

### Ship, letters, interface

| # | Where | Assumption | Difficulty |
|---|---|---|---|
| 30 | `ship_manager.gd:80, 147-270, 573-720` | One ship, one schedule, one approach, one dock plan, one landing point; settlers join the one colony. | hard |
| 31 | `ship_manager.gd:66, 117`, `letter_panel.gd` | One list of letters, about the colony as a whole. | easy |
| 32 | `voyage.gd:89` `instance` | One player vessel (ship and rowboat) as a static, made for the first landing. | medium |
| 33 | `colonist_list.gd:72-260`, `orders_panel.gd`, `colonist_picker.gd` | The lists show every colonist. | easy |
| 34 | `colony.gd:128, 276` | One "Colonists / Housed / Free beds" counter. | easy |
| 35 | `opening_hints.gd:90, 232`, `build_menu.gd`, `build_mode.gd:540-665` | Hints and the build menu look at any building and the one cabin and landing point. | easy |
| 36 | `interaction.gd:872`, `hover_names.gd`, `work_progress.gd`, `work_overlay.gd` | Prompts, hover names and overlays consider every object in the world, every frame. | medium (needs a spatial index) |
| 37 | `held_item_guard.gd:95`, `colonist_view_guard.gd` | Debug checks count tools and colonists world-wide. | easy |

### Saving

| # | Where | Assumption | Difficulty |
|---|---|---|---|
| 38 | `colony.gd:487-660` `save_state`, `workshop_state`, `load_state` | One flat dictionary for one colony. Things are matched back by position; buildings, trees and ground items are not stored; there is no file. | hard |

### Coverage check: every global the code uses

`check.py` confirms each name below is listed here.

- **Autoloads:** `AudioManager`, `FastForward`, `Ui` (no settlement state), `Unlocks` (row 22), `_mcp_game_helper` (editor tool).
- **Groups with one member** (`get_first_node_in_group`): `player`, `hud`, `colony`, `ship_manager` (30), `game_clock` (28), `mine_entrances`, `mine_interiors`, `mine_guard` (21), `plot_manager` (14), `designation_mode` (15), `build_mode`, `unlock_manager` (22), `work_progress` (36), `sleep_skip` (28), `water_layer`, `boardwalk_layers`, `gangplanks` (1, 30), `colonist_picker` (33), `held_item_guard` (37).
- **World-wide groups** (`get_nodes_in_group`): `colonists` (23), `buildings` (13, 24), `storages`, `crates`, `plank_piles`, `sawmills`, `ground_items`, `trees`, `large_stones`, `bundle_piles` (11, 12), `toolboxes`, `saw_blades` (19), `pit_saws`, `beds` (25), `tables`, `baskets`, `dough_boards`, `campfires`, `grinding_stones`, `forges`, `fire_works`, `torches`, `berry_bushes` (26), `grass_patches`, `boulders`, `rocky_mounds`, `mine_sites`, `clay_deposits`, `clay_pits` (11, 21), `build_blockers` (walk planning and placement), `building_interiors` (8), `piers` (20), `bodies`, `char_bars`, `carry_together`, `eaters`, `player`, `build_mode`, `designation_mode`.
- **Static state by script:** world data `water_map.gd` (1); singletons `mine_interior.gd` (21), `voyage.gd` (32), `building_interior.gd` (8); counters `item_ledger.gd`, `forge.gd`, `bloomery.gd`, `charcoal_burn.gd`, `clay_deposit.gd`, `large_stone.gd` (17); switches `plank_guard.gd`; caches that need no change `bed.gd`, `bundle_art.gd`, `campfire.gd`, `character_animator.gd`, `character_hands.gd`, `colonist_fear.gd`, `colonist_frames.gd`, `food_config.gd`, `ground_placement.gd`, `items.gd`, `palette_swap.gd`, `pixel_icons.gd`, `player_palette.gd`, `settler_data.gd`, `stone_art.gd`, `tool_config.gd`, `water_layer.gd`.

## Part D. Recommendation

### Bottlenecks, worst first

| # | Bottleneck | Evidence | Fix |
|---|---|---|---|
| 1 | Walk planning: collects every obstacle, routes round rectangle corners, replans every 0.5 s per walker | a short path: 0.3 ms with 18 obstacles, 1.2 ms with 644; a long one at 16x: 8.5 ms; about 70% of colonist time at 100 | grid pathfinding with obstacles kept up to date, paths kept until something changes, a per-frame budget |
| 2 | Per-frame whole-map water scans (`water_layer._ambient`, `_ocean_ambient`; also `interaction._water_cell`) | 3 ms a frame at 1x, 29 ms at 16x, with nobody doing anything | search only near the player, or cache per cell change. Small job |
| 3 | Free-ground search tries hundreds of spots against every object | 140 ms a frame at 16x with 100 colonists; worst frame 10 s | spatial grid: test only nearby cells |
| 4 | Job search scans and sorts everything, with an expensive comparison, and idle colonists retry constantly | 13 to 34 ms per pick at 1,000 jobs, up to 240 ms at 5,000 | job lists kept as events happen, bucketed by place; take the nearest, do not sort all |
| 5 | Work done per target every frame: marks, overlays, prompt candidates | +175 ms a frame for 3,300 marks; overlays 19 ms for 1,700 blueprints; prompts 10 ms at 16x | only what is on screen, only when it changes |
| 6 | Every thing is a live node; all water is one canvas item | 18 ms a frame at 16x with water hidden; 4 s of start-up frames | data first, nodes only near the player, drawing per chunk |

Not bottlenecks today: the island generator, the routing grid, memory, save size, the GPU, animation and y-sort.

### Recommended architecture

**1. Chunked world storage and loading.** Split the world into chunks of 32 x 32 cells (1,024 px). A chunk is *data*: terrain bytes, water distance, and a list of object records (kind, position, state). Nodes exist only for the chunks around the camera; leaving a chunk writes its nodes back to records. Each loaded chunk draws its own water and ground. A spatial grid over the records answers "what is near here" and replaces world-wide group scans. Generate the coast and rivers once at world creation (cheap: about 15 µs a cell here, linear), then detail chunks on demand from the seed. Keep one world coordinate system outdoors; give interiors and mines their own spaces instead of parking them beside the map. **Hard part:** every system today holds node references (claims, tasks, homes, tools). They need stable ids that survive a node being unloaded. That is the real work in chunking, more than the tiles.

**2. Hierarchical pathfinding.** Per chunk, an `AStarGrid2D` of 16 px points with obstacles marked solid when things are built or removed. Between chunks, a small graph of crossing points (the HPA* idea) gives the route; the fine grid is searched only for the chunk being walked. Keep a path until an obstacle on it changes or the walker is stuck, and serve requests from a queue with a per-frame time budget. The measurements support this: the existing grid search is about 6 µs for a short query, 50 to 200 times cheaper than today's walk path. **Risks:** movement will look different (grid corners; needs smoothing), and doors, rooms, boardwalks and the mine all have their own routing now.

**3. Per-settlement job boards and storage.** Introduce a `Settlement`: id, centre and reach, colonists, job board, stock registry, toolboxes, beds, farm cells, designations, and links to its pier and mine. Jobs are posted when something happens (marked, built, dropped) into lists by kind and chunk; a colonist takes the nearest suitable one. All `Logistics` queries take a settlement. Moving goods or people between settlements is an explicit job, never a side effect of "nearest". Do this while there is still only one settlement, so behaviour can be checked against today's.

**4. Level of detail.** The settlement the player is in runs as now. The others become a record that is advanced in steps (per game hour, and at once when time is skipped):
- **Tracked:** each colonist as a line (name, look, background, role, stance, needs as two numbers, bed or not); a stock ledger by item kind, including tool wear in coarse bands; buildings and their functions (beds, stations, storage room); standing orders ("keep 40 planks", "keep 3 days of food", an ordered build queue, which roles get priority); resources within reach (trees, ore, farm cells, regrowth); pier, ship and letter state; a log of events.
- **Rules:** production per role per day from rates measured in the full simulation, limited by inputs, tools, station count and walking distance; consumption of food and fuel; events (ship arrives, tool breaks, food runs out, someone leaves).
- **Switching:** on leaving, collapse nodes into the ledger; on arriving, place goods back into stores and colonists into plausible places. Items must be conserved both ways, with a test that counts them.
- **Why it is the hardest part:** the full simulation's results depend on walking, claims and timing that a rate cannot reproduce. Players will notice if leaving a settlement is better or worse than staying. Keep the abstract rules deliberately simpler and a little less productive, show them in the interface, and never run two versions of a rule that can drift apart unnoticed.

**5. Fog of war and map view.** Three states per 4 x 4 cell block (unknown, seen before, in sight now), a few kilobytes even for a 512 x 512 world. Draw the map view from terrain bytes as a small image (one pixel per cell), updated per chunk, with settlement markers, known coasts and the ship's route. The mine already does a version of the idea with remembered cells. This is one of the easier stages once chunks exist.

**6. Travel.** Use the sailing and rowing that exist for the sea: board at a pier or anchorage, steer along the coast, row ashore (`voyage.gd`, `ship.gd`, `rowboat.gd`), which means turning the one-off intro vessel into a persistent player-owned one with a position in the world. For distance, add "sail to" and "walk to" a known place from the map view, which advances the clock, runs the abstract settlements for that span and loads the destination; offer hand steering only for the interesting parts (approach, landing, unexplored coast). Overland first: walking in real time between neighbouring settlements, then fast travel along routes already walked. **Risk:** open sea on a continent map is long and empty; do not require it to be steered.

**7. Order of work.**

| Stage | What | Size | Main risk |
|--:|---|---|---|
| 1 | **Spatial index and no per-frame whole-map work:** one grid of what is where; water sounds, prompts, hover, free-ground search, marks and overlays use it | small to medium | missing a case where an object moves or vanishes; the existing checks should catch it |
| 2 | Grid pathfinding with incremental obstacles and a path budget | medium | behaviour changes in walking, doors and rooms |
| 3 | A real save file for the whole world, with stable ids for things | medium to large | every system's references; this is the groundwork for chunks and abstraction |
| 4 | `Settlement` object: job board, logistics, beds, food, tools, interface per settlement (still one settlement) | large | touches most scripts; world-wide assumptions hide in small lookups (Part C) |
| 5 | Chunked world, streaming, per-chunk drawing, a continent generator | large | coordinates, interiors, mine, tests that assume the 20 x 20 map |
| 6 | Abstracted settlements and standing orders | large | balance and trust; item conservation |
| 7 | Map view and fog of war | small to medium | little |
| 8 | Travel between settlements | medium | pacing |

Found a second settlement only after stage 4. Stages 1 and 2 pay off even if the continent is never built.

### What is realistic in Godot 4 Compatibility with 32 x 32 tiles

These are **estimates** from the measurements above, not measurements of the proposed design.

- **Today, unchanged:** at 60 fps, either about 2x area (54 x 54 cells) with a few colonists, or today's area with about 30.
- **After stages 1 and 2:** perhaps 4x (76 x 76 cells) with 40 to 50 colonists at 60 fps. At 8x to 16x the live nodes and the unchunked water would still cost too much (at 16x, taking away the water scans and most of the prompt cost still leaves about 18 ms a frame before any colonist), so expect 30 fps there until stage 5.
- **With chunking and abstraction:** a continent of about **256 x 256 cells (45 times today's area)** is a sensible target, **512 x 512** possible if generation shows a loading screen and travel is mostly fast travel. In the active settlement **about 60 fully simulated colonists**, with several settlements and a few hundred colonists in total in abstract form.
- **Be wary of** promising 100 or more fully simulated colonists on screen in GDScript with this design of colonist (each is a deep script object doing its own searching). That would need a different kind of simulation, or moving the hot loops to native code.
- **Not tested and worth checking early:** an exported release build (it will move all these numbers), a slower machine, and memory after hours of play.

## Reproducing

    python tools/scale_test/run_all.py --force      # all measurements (about 25 minutes, quiet)
    python tools/scale_test/summarize.py --into     # rewrite the tables in this file
    python tools/scale_test/check.py                # the five self-check lines

## Stage 1: spatial index and no per-frame whole-map work (done 2026-11-28)

Lookups only: what the game decides is meant to be the same as before. Measured with `python tools/scale_test/stage_run.py before|after`, then `stage_summary.py --into`: the same machine and settings, debug build, both on the same day, on frozen copies of the code before and after.

<!-- STAGE1 TABLES START -->
### Drawing and standing still (quiet mode, two runs each, means)

|  | 1x before | 1x after | 4x before | 4x after | 16x before | 16x after |
|---|---|---|---|---|---|---|
| standing still: frame ms, mean | 7.40 | 2.17 | 20.1 | 2.44 | 57.2 | 3.63 |
| standing still: frame ms, 95th percentile | 8.94 | 2.58 | 26.7 | 2.96 | 76.3 | 4.81 |
| camera moving: frame ms, mean | 7.71 | 2.22 | 17.8 | 2.56 | 55.2 | 3.28 |
| camera moving: frame ms, 95th percentile | 8.48 | 2.70 | 26.5 | 3.33 | 74.9 | 3.86 |
| standing still, ms a frame: water sounds (`_ambient` + `_ocean_ambient`) | 2.94 | 0.025 | 9.17 | 0.028 | 27.7 | 0.028 |
| standing still, ms a frame: water drawing (`_draw`) | 0.037 | none | 0.29 | none | 2.05 | none |
| standing still, ms a frame: prompts (`interaction._process`) | 0.67 | 0.39 | 3.13 | 0.40 | 11.0 | 0.45 |
| standing still, ms a frame: hover names | 0.33 | 0.13 | 0.81 | 0.13 | 1.69 | 0.14 |
| standing still, ms a frame: tree bases (`tree_blocker._process`) | 0.018 | none | 0.13 | none | 0.69 | none |

### 20 and 50 colonists on the 1x map (quiet mode, two runs each)

| 1x map | 20 colonists before | 20 colonists after | 50 colonists before | 50 colonists after |
|---|---|---|---|---|
| frame ms, mean | 12.7 | 6.85 | 24.2 | 15.3 |
| frame ms, median | 10.8 | 6.64 | 20.1 | 13.2 |
| frame ms, 95th percentile | 16.6 | 8.26 | 41.4 | 24.8 |
| frame ms, worst (each run) | 65.3, 57.0 | 41.7, 15.4 | 484, 294 | 50.5, 48.2 |
| frames per second | 79.1 | 146 | 41.4 | 65.2 |

### Each lookup, old and new (headless; the old one is the same build with the debug switch `SpatialIndex.full_scan`)

| ms per call (median) | 1x old | 1x new | 4x old | 4x new | 16x old | 16x new |
|---|---|---|---|---|---|---|
| 20 free-ground searches | 1.93 | 2.06 | 23.3 | 3.54 | 84.2 | 2.24 |
| 50 placement checks (rect_blocked) | 0.80 | 0.71 | 10.1 | 1.66 | 46.3 | 0.81 |
| bed | 0.002 | 0.008 | 0.002 | 0.015 | 0.001 | 0.007 |
| both water sounds, walking (per move) | 2.01 | 0.13 | 8.66 | 0.23 | 37.0 | 0.22 |
| crate items | 0.014 | 0.018 | 0.10 | 0.039 | 0.25 | 0.018 |
| draw 400 marks (per frame) | 2.39 | 0.79 | 3.04 | 0.86 | 1.88 | 0.41 |
| fresh water for a job | 0.15 | 0.21 | 0.38 | 0.58 | 0.38 | 0.59 |
| hover name (per frame) | 0.32 | 0.11 | 2.33 | 0.18 | 6.10 | 0.16 |
| job pick: builder, 100 blueprints | 6.64 | 0.76 | 5.90 | 1.19 | 3.30 | 0.68 |
| job pick: chop task, 300 trees | 3.87 | 1.08 | 2.88 | 1.73 | 2.57 | 1.05 |
| job pick: hauler, 800 things | 18.8 | 2.67 | 26.2 | 0.77 | 16.7 | 0.20 |
| job pick: lumberjack | 1.11 | 0.86 | 1.41 | 0.31 | 1.16 | 0.11 |
| loose logs | 0.005 | 0.002 | 0.042 | 0.002 | 0.11 | 0.002 |
| material source (branch) | 0.041 | 0.053 | 0.47 | 0.065 | 1.42 | 0.073 |
| nearest large stone | 0.002 | 0.009 | 0.005 | 0.016 | 0.004 | 0.011 |
| nearest ocean | 1.53 | 0.064 | 5.20 | 0.079 | 20.1 | 0.077 |
| nearest water | 0.61 | 0.035 | 2.56 | 0.064 | 12.9 | 0.11 |
| prompt candidates (per frame) | 0.24 | 0.29 | 1.90 | 0.42 | 5.74 | 0.24 |
| ripe bush | 0.20 | 0.14 | 17.3 | 0.48 | 262 | 0.12 |
| cells and objects looked at per frame, standing still (most / mean of 600 frames) | - | 229 / 212 | - | 234 / 216 | - | 241 / 224 |

### The job board with many jobs (headless; before = the audit's runs, Part A)

|  | 1x, 1000 jobs before | after | 16x, 1000 jobs before | after | 1x, 5000 jobs before | after |
|---|---|---|---|---|---|---|
| one pick: hauler role, ms | 13.8 | 2.21 | 22.2 | 1.54 | 135 | 17.1 |
| one pick: builder role, ms | 13.2 | 2.18 | 13.6 | 2.16 | 105 | 13.2 |
| one pick: build task, ms | 12.8 | 2.03 | 12.6 | 3.28 | 79.6 | 17.1 |
| one pick: chop task, ms | 2.38 | 1.16 | 2.47 | 2.38 | 15.1 | 7.73 |
| one pick: lumberjack role, ms | 0.57 | 1.11 | 0.56 | 0.12 | 3.30 | 4.14 |
| frame ms, jobs standing (headless) | 15.3 | 7.36 | 56.5 | 7.84 | 75.0 | 35.6 |
| frame ms, jobs marked (headless) | 26.1 | 8.59 | 67.6 | 7.90 | 253 | 48.9 |
<!-- STAGE1 TABLES END -->

Reading the tables:
- The colonist "before" runs of this section are slower or faster than Part B's by the usual spread (Part B measured 36.9 ms a frame at 50 colonists, today's "before" about 24 ms). Compare before and after within this section only.
- "Old" in the lookup table is the new build with the debug switch on. For two things that is faster than the code really was (the blueprint list and the mark outlines grew with the square of their number and no longer do); the job board table and the frame tables compare with the real old code.
- A few very cheap lookups (bed, nearest large stone, branch source, fresh water, and prompt candidates on the small map) cost a few microseconds to a fraction of a millisecond more than before. A lumberjack pick with the jobs packed onto the small map got slower too (0.57 to 1.1 ms at 1,000 jobs, 3.3 to 4.1 ms at 5,000).
- The job board and lookup runs are one run each; the drawing and colonist runs are two.

### How it works
- `scripts/spatial_index.gd` (`SpatialIndex`): buckets of 8 x 8 cells, one list per kind (node groups; ground items by type; delimbed trees by where their log lies; felled trees; water edge cells by sort of water). Things in rooms and the mine are listed apart. API: `add`, `remove`, `move`, `query_radius`, `query_rect`, `nearest` (with a filter and an optional claimant), and ring searches that hand out candidates in order of cost.
- Kept current by `SpatialIndex.track(self)` in each thing's `_ready`, `moved(self)` on its transform notification, `refresh(self)` when its groups or type change, `log_moved(trunk)` for a dragged log. `check()` and `check_water()` compare it with a full scan; every self-check world, the bug-bash (every 5 s) and world 55 run them.
- Same answers: lists come back in scene-tree order and ties go to the first, as before. Where two job candidates are exactly equally far, the old full sort decides. World 55 asks every converted lookup both ways on 1,000 random states.
- `SpatialIndex.full_scan` is the debug switch back to the old scans. It, the `*_scan` / `*_candidates` / `_sorted_by_*` functions and `scripts/index_check.gd`'s comparisons can be deleted once nobody needs the comparison.

### Converted
| what | now looks at |
|---|---|
| brook and surf sound | edge cells of the buckets near the player's bucket, listed again only on a bucket or water change; nothing while he stands still |
| water drawing | blocks of 8 x 8 cells, both shimmer frames drawn once; a frame change shows one set and hides the other, and blocks off the screen are not rendered |
| nearest water / ocean / fresh water | rings of buckets outwards |
| `rect_blocked`, `is_free`, free-ground search, placement and tilling checks | what stands near the rectangle; a search gathers its surroundings once |
| prompts, clicks, hover names, colonist under the mouse | what is near the player's feet and the mouse (and the far-reaching things: piers) |
| marks: box selection, icons, outlines | trees, boulders and pit saws near the box; icons and outlines only for marks on the screen (each other mark costs one look) |
| progress overlays | only for what is on the screen |
| hauler, builder, builder's quarry, lumberjack picks; marked-task picks | rings outwards, stopping at the first one taken; a list of marks is no longer sorted |
| nearest storage, pit saw, sawmill, toolbox, plank / stone / material source, ripe bush, bed, tool | ring search |
| loose logs, crate items, stray tools, cook / farm / smith / forge stock | the list of delimbed trees, or the lists of those item types |
| assist copies (chop, pull), mine loose items, "any felled tree?" | near the player / the mine's room / the felled list |
| trees, tree bases, grass, bushes, boulders, clay deposits | no per-frame work while nothing is happening to them |

### Not converted, and why
- **The walk planner** (stage 2, below) and build mode's "Would block the way" check (a flood fill of the whole map over every obstacle and key point, at most every 0.12 s while placing): both are path finding.
- **Once per world** (island generation, shore pieces, ocean depth, dock and landing planning, scattering) and the water edge lists (one pass when the water changes: a pier or the gangplank).
- **Small groups that grow with the settlement, not the map:** loops over buildings (free beds, hints, doors, room counts), pit saws, colonists, crates (ranked by their host's door, not their own place), storages and piles in the plank guard, the toolbox or campfire a sleeper lies down by.
- **Lists that grow with work, not the map:** `Logistics.blueprints` is still built whole for a builder (without the quadratic step), a list of marks is still read once per pick and per frame, and the stock counts read every item of their types.
- **Not covered by an index:** questions about where somebody is *going* (a colonist's target point), and things ranked by another thing's place (a crate by its door).
- **Still grows with density:** with 5,000 jobs on the small map almost everything is "near", and the prompt candidates cost about as much as there are things round the player.
- Live nodes themselves (drawing order, rendering, the remaining per-object processing of beds, crates, fires and buildings) are stage 5.

### For stage 2: where the walk planner gathers obstacles
`Footprints.base_rects(tree)` (`footprints.gd`) collects the collision rectangle of every solid thing and every tree on the map. It is called for every plan by `colonist.gd` `_path_to`, `main_character.gd` `_walk_to`, `eat_trip.gd`, `worker_rest.gd` `_begin_sleep`, for rooms by `building_interior.gd` `solid_rects`, and by build mode's blocking check. `Footprints.path_around` then tests every rectangle for every leg. Stage 2 can ask the index for what lies in a corridor round the leg (`Footprints.base_rects_near`), widening it when the path leaves it; the water router (`WaterMap.route`, one grid over the whole map) is the other map-sized part.

## Stage 2: kept walks and a navigation grid (done 2026-11-29)

Goal: stop collecting every obstacle for every plan and planning again every half second. Measured with `python tools/scale_test/stage2_run.py`, then `stage2_summary.py --into`: before (commit `f8478eb`, stage 1) and after in turn, on frozen copies, same machine and settings, debug build, one run at a time.

<!-- STAGE2 TABLES START -->
### Colonists on the 1x map (quiet mode, debug build; medians of the rounds)

| 1x map | 5 colonists before | after | 20 colonists before | after | 50 colonists before | after | 100 colonists before | after | 200 colonists before | after |
|---|---|---|---|---|---|---|---|---|---|---|
| frame ms, mean | 4.22 | 4.24 | 8.06 | 7.93 | 16.7 | 14.8 | 85.1 | 29.7 | 370 | 72.4 |
| frame ms, median | 3.54 | 3.64 | 6.73 | 6.85 | 13.9 | 13.4 | 76.5 | 25.1 | 340 | 57.2 |
| frame ms, 95th percentile | 4.43 | 4.51 | 9.89 | 8.68 | 28.8 | 27.2 | 177 | 65.9 | 619 | 155 |
| frames per second | 237 | 236 | 124 | 126 | 59.9 | 67.6 | 11.8 | 33.7 | 2.70 | 13.8 |
| colonist update, ms a frame | 0.74 | 0.77 | 2.37 | 2.31 | 7.79 | 5.95 | 68.2 | 14.7 | 320 | 46.6 |
| cost per colonist, ms a frame | 0.15 | 0.15 | 0.12 | 0.12 | 0.16 | 0.12 | 0.68 | 0.15 | 1.60 | 0.23 |
| walk planning, ms a frame (before `_path_to`; after `WalkRoute.ask` + `keep`) | 0.016 | 0.033 | 0.14 | 0.093 | 2.45 | 0.53 | 48.5 | 1.83 | 206 | 5.68 |
| walk plans a frame | 0.030 | 0.010 | 0.17 | 0.020 | 0.65 | 0.20 | 5.97 | 0.56 | 14.7 | 1.40 |

Frame ms (mean) of each round: 5 before: 4.33, 4.22, 3.76; 5 after: 4.24, 4.38, 3.81; 20 before: 8.06, 8.16, 7.37; 20 after: 7.97, 7.93, 7.31; 50 before: 16.7, 17.1, 16.4; 50 after: 14.8, 17.4, 14.4; 100 before: 71.0, 85.1, 91.0; 100 after: 27.4, 29.8, 29.7; 200 before: 346, 370, 370; 200 after: 72.5, 72.4, 71.7.

Where 60 fps ends on the 1x map (interpolated between the counts measured, mean frame time): before: **about 50 colonists** (50 colonists: 16.7 ms a frame); after: **about 56 colonists** (50 colonists: 14.8 ms a frame).

### Path queries and the grid (headless)

|  | 1x before | after | 4x before | after | 16x before | after |
|---|---|---|---|---|---|---|
| 1,000 short walk queries, ms | 263 | 51.1 | 441 | 35.8 | 1188 | 33.4 |
| 1,000 long walk queries, ms | 828 | 215 | 2568 | 458 | 8183 | 794 |

| navigation grid | 1x | 4x | 16x |
|---|---|---|---|
| solid things listed | 19.0 | 129 | 645 |
| grid build from nothing, ms | 0.12 | 0.86 | 5.46 |
| grid memory, KB | 57.0 | 391 | 1940 |
| one incremental update, ms | 0.004 | 0.004 | 0.004 |
| one A* backup query (short), ms | 0.31 | 0.29 | 0.30 |
| mine grid build, ms (1536 cells) | 0.12 | 0.11 | 0.12 |
| one mine cell update, ms | 0.0002 | 0.0002 | 0.0002 |
<!-- STAGE2 TABLES END -->

Reading the tables:
- **50 colonists run at 60 fps** (14.8 ms a frame, median of three rounds; one round was 17.4 ms, about 57 fps, so there is little to spare). Before stage 2 the same machine managed about 60 fps at 50 too (16.7 ms) on this day. Part B measured 36.9 ms and stage 1 measured 15.3 ms for 50 colonists on other days: compare before and after within this section only.
- 60 fps now ends at about 56 colonists (about 50 before). The large gain is higher up: 100 colonists 85 to 30 ms a frame, 200 colonists 370 to 72 ms.
- Walk planning at 100 colonists fell from 48.5 to 1.8 ms a frame. What is left at 50 is the order AI, the prompts (`interaction._process`, about 2 ms) and the progress overlays; at 200 the job search (`pick_for`, about 18 ms) is the largest single cost.
- Colonist runs were measured on the 1x map only. Path queries and the grid were measured at 1x, 4x and 16x.

### How walking works now
- **The shape of a walk is the same rule as before** (`Footprints.path_around`: straight, round the corners of what is in the way, round the sea by the 16 px water grid). Movement is free, not cell to cell, so the rule was kept and only its input changed: `NavGrid` (`scripts/nav_grid.gd`) keeps every solid rectangle listed in 32 px cells, and a query looks at what is listed along each leg instead of collecting the whole map.
- **An 8 px `AStarGrid2D`** (8 directions, no cutting corners), built for the neighbourhood of one query, is used only where the corner rule gave up and its way crosses something solid. Outdoors a walk is never "unreachable", as before.
- **One function keeps the grid current:** `NavGrid.sync(node)` (also `touch` and `forget`), called by the spatial index when a thing is added, moved or removed, and after a collision shape is switched. `NavGrid.check()` compares the grid with a full recomputation; every self-check world, the bug-bash and world 56 run it.
- **Where there is a grid:** one for the island and the building rooms (same coordinate space); the mine keeps its own 32 px, 4-direction `AStarGrid2D`, updated when a cell is dug, now with a version number and a cache of ways that are not there. There are no cost weights and no door state in the game, so there is no `set_cost`.
- **Replanning** (`scripts/walk_route.gd`): a walker keeps his way until the goal changes, something changes along what is left of it (region versions, water, digging), he makes no headway for 1 s, or he is somewhere else than it leads (a door).
- **Budget:** at most `PATH_QUERIES_PER_FRAME = 8` plans a frame, oldest first. A walker who waits keeps to his old way, or stands; he is never told he has arrived. No query is spread over several frames.
- **Colonists and each other:** as before, they are not obstacles. They keep apart only where they stop (chosen spots, door strips), give way to the player when frightened, and keep a route clear of the player.
- **Not changed:** the vessels' movement, build mode's "Would block the way" flood fill, job choice. `NavGrid.route_to_any` (several acceptable goals) exists, but jobs still choose their spot as before. The player and the old test workers use the corner rule without a kept route.
- `BB_OLD_PATH=1` switches back to the old planner.

### Differences from the old walking
- Where the old rule would walk through something solid, the new one goes round.
- A way is no longer planned again from every half second's position, so a few walks differ slightly: in world 56, 18 of 22 recorded walks stay within 0.5 px; the largest difference is 10.2 px on one walk across the map, where the old planner switches between two ways as its timer fires (the old planner against itself, timer shifted by a quarter second: 6.9 px). World 56 item 8 is marked FAIL by that measure.
- Under load, a walker may start a few frames later.

### Check results
- World 56 (`scripts/nav_check.gd`): grid against recomputation after 10,000 random changes, no differences; 5,000 start and goal pairs reach the same end as the old planner's; a blueprint placed across a walk is replanned in 0.017 s; an unreachable mine goal is searched once and cached; doors and the mine work.
- Path length (item 3): the settlement is random, and so is the result. In the last three runs 4,908 to 4,995 of 5,000 walks had identical points, none was more than 10% longer, and 0, 1 and 81 were more than 10% shorter (ways the A* grid took round something the old rule walked through). Item 3 allows 50 outside 10%, so the run with 81 is marked FAIL.
- Item 4 (50 colonists, 10 game minutes) once recorded one colonist a few pixels inside a tree's base; six later runs recorded none. The cause was not identified.

### Reproducing

    python tools/scale_test/stage2_run.py               # about 45 minutes, quiet and headless
    python tools/scale_test/stage2_summary.py --into
    python tools/run_game.py check 56 --timeout 2700

## Stage 3: Save system (done 2026-11-29)

### Format
- One folder per save under `user://saves/`: `slot1`, `slot2`, `slot3`, `auto`. In it: `header.json` (save_version, game_version, name, real time, game day and time, colonist count, place, state size and MD5), `state.json`, `thumb.png` (160 x 90, the world without the menus; none in a headless run).
- **JSON**, tab-indented: a state is 2 to 65 KB at today's size and 579 KB at 16x, so a binary form would gain little, and a readable file can be checked and compared. Fractions are rounded to 8 places and whole ones written as integers, so save, load, save gives the same text. Engine types JSON lacks are tagged (`~v2`, `~v2i`, `~sn`, `~r2`).
- **Writing** goes to `<slot>.new`, is read back and compared, then the previous good save is renamed to `<slot>.bak` and the new folder takes its name. A broken save never replaces a good backup. A damaged file (size, checksum, JSON, missing part) or one from a newer version gives a message in the panel; "Load earlier copy" reads the backup.
- **Versions:** `save_version` (now 1); `SaveFiles._migrate` runs `migrate_vN_to_vN+1` in turn (`migrate_v1_to_v2` is empty).
- **World = seed + changes.** The seed, the landing choice and the scatter numbers make the island again. Only what differs is stored, in chunks of 16 x 16 cells: `removed` (ids the seed makes that are gone), `changed`, `added`. Every thing has a stable id (`g:kind:x,y` from the seed, `s:name` written into the scene, `o:N` others, `c:N` colonists) and `settlement_id` 0.

### Saved (primary state)
- **World:** seed, preview or live world, opening mode, size, landing site, the vessel state, the previewed trees, scatter numbers; every changed, removed or added thing: trees (stage, hits, falling, logs, where the trunk lies), boulders and clay (charges, what is left, partial progress), mounds, the mine entrance, bushes, grass, rubble, loose items and tools (durability, seeds, scoops), saw blades, baskets, dough boards, piles, bundles, beds, large stones.
- **Buildings and blueprints:** type, place, state, delivered materials, progress, residents, pier and mine-site cells; Storage and Sawmill stocks; pit saw (stage, blade and its wear, progress, timer); crate and toolbox contents; Forge, charcoal burn and bloomery contents and running work; campfire; grinding stone; torches; things on tables.
- **Colonists:** name, palette, friend, background, place and facing, indoors / bed / asleep outside / arriving / dead, home and bed, energy and food, held item, dragged log or stone, pocket torches, stance, post, roles, tasks (designation marks), fear, leaving, nights without a bed, the current job as a goal.
- **Player:** place, facing, building or mine, sleeping, needs, held things, what is dragged.
- **Mine:** seed, size, dug cells, ore, remembered cells, marks, partly dug cells.
- **Ship, rowboat, voyage:** schedule and phase, offer and reply, letters, settlers still to land, supplies, anchorage, gangplank, random state; voyage mode, vessel positions, rowboat cargo, hints said.
- **Other:** day, time and clock speed; unlocks and stars; farm plots; opening hints; fast-forward speed; the open letter; production totals; the colony's tasks and random state.

### Rebuilt on load (never saved)
Spatial index, navigation grids, mine grid, water map, ocean distance and bands, lights, the pier's walkable cells, room scenes and their drawn stock, paths, jobs, job-board entries, claims and reservations, tool reservations, colonist count label, panels, outlines. The index and navigation consistency checks run once after each load.

### Written in released form (restarts after a load)
- A walk, a meal in progress or a work swing: the colonist stands where they are and takes the saved job goal up again. Claims are dropped and the job board gives them out again.
- A tool borrowed for one action and a toolbox carried by two: set down or put back.
- A running pit saw: loaded, with the sawn time kept.
- Work held by presses (Forge repair or hand work, grinding, kneading): the press count starts again; nothing is used up. Partial digging, quarrying and clay are kept.
- A player asleep: the sleep and its time skip begin again.

### Not saved
Speech bubbles, messages on screen, panels other than the open letter, the camera (it centres on the player), global random numbers (what happens after a load can differ from what would have happened). Seed-made things that are unchanged are not stored, so a later change to the island or scatter generator would move them under an old save; such a change needs a version step.

### Times and sizes
`python tools/scale_test/run_all.py --only savegame --areas 1,16 --force` (headless, debug build, 20 colonists, medians; 16x is the throwaway copy with 485 trees, 903 loose items and 1,898 stored entries).

| | 1x | 16x |
|---|--:|--:|
| state file, KB | 44.6 | 579 |
| main thread per save (read the world), ms | 3.6 (worst 7.1) | 48 (worst 55) |
| writing thread, ms | 29 | 112 |
| read and check the files, ms | 2.6 | 23 |
| load, world freed to world ready, ms (behind the fade) | 292 | 1,732 |
| same state after the load | yes | yes |

The first save once held the game for about 340 ms while job scripts were compiled; they are now compiled when the game starts, and the rounding of values runs on the writing thread.

### Checks
World 57 (`scripts/save_check.gd`, 11 items and the menus) and bug-bash scenario 13 (play, save, load, compare, play on). `BB_SAVE_DIR` keeps test saves out of the player's folder.
