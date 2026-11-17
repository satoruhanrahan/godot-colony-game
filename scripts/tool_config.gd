extends Resource

# THE TOOLS OF WORK in one place (assets/tool_config.tres; ToolConfig.cfg() loads it, falling back to these defaults).
#
# job_tools is THE table: which tool each kind of job needs ("" = none). The colonists' work jobs (work_jobs.gd) and the Assist me copies
# (colonist_order_ai.gd) look their tool up here through tool_for(). Jobs that need none (hauling, sawing, pulling grass, following,
# eating, carrying things) say "". There is no handheld saw in the game (the pit saw's blade is part of the pit saw), and the bucket and
# the seed bag are carried items, not tools, so none of them is a row with a tool.

static var _cached: Resource = null

static func cfg() -> Resource:
	if _cached == null:
		var path: String = "res://assets/tool_config.tres"
		_cached = load(path) if ResourceLoader.exists(path) else (load("res://scripts/tool_config.gd") as GDScript).new()
	return _cached

# job -> tool
@export var job_tools: Dictionary = {
	&"chop": &"axe", &"delimb": &"axe",
	&"build": &"hammer", &"hammer": &"hammer", &"dismantle": &"hammer",
	&"dig": &"shovel",
	&"quarry": &"pickaxe", &"mining": &"pickaxe",
	&"till": &"hoe", &"harvest": &"sickle",
	&"light_fire": &"fire_starter",
	&"saw": &"", &"pull": &"", &"water": &"", &"haul": &"", &"follow": &"", &"eat": &"", &"carry": &"",
}
# --- Tool wear (tool_wear.gd does the sums) ---------------------------------------------------------------------------------------------
# The durability of a NEW tool, in action ticks (one unit per strike / hit / press / scoop / sawing second; never per frame): the axe 120 chops, the hoe 150 tills, the
# sickle 150 cuts, the hammer 200 hits, the shovel 150 digs, the saw blade 100 sawing ticks, the bucket 300 scoops. The pickaxe is 150 units: 2 per dug mine cell and 2 per quarry charge (mine_dig_wear, quarry_wear).
@export var max_durability: Dictionary = {
	&"axe": 120, &"hoe": 150, &"sickle": 150, &"hammer": 200, &"shovel": 150, &"saw_blade": 100, &"bucket": 300, &"pickaxe": 150,
}
# Things that never wear (listed, not forgotten): the seed bag, the fire starter and the basket.
@export var no_wear: Array[StringName] = [&"seed_bag", &"fire_starter", &"basket"]
@export var wear_per_tick: int = 1
# The PICKAXE wears per finished action, not per second: a dug mine cell costs this many units (a fresh pickaxe of 150 digs 75 cells) and a finished boulder charge this many
# (the cell or the charge in hand is always completed first: the wear is taken when it is done). The other tools keep their one unit per action tick.
@export var mine_dig_wear: int = 2
@export var quarry_wear: int = 2
# At or below this share of its maximum a tool "needs repair": colonists do not take it for a new job, and one in use is finished for the action in hand, then put back.
@export var repair_fraction: float = 0.15
# The Smith mends the tools that are below this share.
@export var smith_fraction: float = 0.5
# --- Smelting iron ore at the Forge (forge.gd smelt_recipe is the one place that reads these) -------------------------------------------------------------------
# One smelt takes ore_per_ingot iron ore and fuel_per_ingot fuel (branches; a log counts as log_fuel_value of them), takes smelt_time seconds of game time, wears no tool and makes
# ingots_per_smelt iron ingot(s). The Smith smelts when the colony holds fewer than ingot_target ingots (crates and what lies about) and the ore and fuel are there, but a tool under
# smith_urgent_fraction of its durability is mended first. The panel's count goes from 1 to smelt_max_count.
@export var ore_per_ingot: int = 2
@export var fuel_per_ingot: int = 3
@export var log_fuel_value: int = 3
@export var smelt_time: float = 10.0
@export var ingots_per_smelt: int = 1
@export var ingot_target: int = 6
@export var smith_urgent_fraction: float = 0.25
@export var smelt_max_count: int = 10
# --- Clay (clay_deposit.gd) ---------------------------------------------------------------------------------------------------------------------------------
# Clay is dug at a deposit with the tool named here (the ONE place that says which: the shovel, the same tool that digs the pit saw's hole): holding E, one dig takes clay_dig_time seconds
# (a tired or hungry player takes longer), wears that tool by clay_dig_wear when it is done and gives 1 clay beside the deposit. A deposit holds clay_per_deposit clay, then it is a pit.
@export var clay_tool: StringName = &"shovel"
@export var clay_dig_time: float = 5.0
@export var clay_dig_wear: int = 2
@export var clay_per_deposit: int = 15
# One sawing tick of the pit saw's blade is this many seconds of sawing.
@export var saw_tick_seconds: float = 1.0

# A loose tool this close (px) to him may be fetched when no toolbox has one.
@export var tool_fetch_radius_px: float = 400.0
# He puts the tool back after this long with nothing to use it on.
@export var tool_return_idle_seconds: float = 10.0
# While a tool is missing he looks again at least this often (and at once when it turns up) and does not repeat the message.
@export var tool_recheck_seconds: float = 10.0
# Taking a tool out of the toolbox (or putting it back) takes this long, lid open.
@export var tool_take_seconds: float = 0.5

static func tool_for(job: StringName) -> StringName:
	return cfg().job_tools.get(job, &"")
