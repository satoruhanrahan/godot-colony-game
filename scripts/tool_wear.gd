class_name ToolWear
extends RefCounted

# TOOL WEAR in one place. Every tool is an individual thing with a DURABILITY (whole units, 0 .. its maximum): one unit is lost per ACTION TICK (a strike of the
# axe, a hit of the hammer, a press of the hoe ...: never per frame). The numbers are ToolConfig's exports (max_durability, no_wear, repair_fraction ...), so this
# file only does the sums.
#
#   durability -1 means "new": a tool that never recorded a value (a loose one in the scene, one a test made) is at its maximum.
#   worn out      = 0 (it cannot be used for its action: "The axe is worn out").
#   needs repair  = at or below repair_fraction (15 %) of its maximum: colonists never take such a tool for a new job, and one that reaches it while in use is finished for
#                   the action in hand and goes back to the toolbox ("Axe needs repair").
#   Wear is physical only: nothing else changes as a tool wears (no speed change, no morale, no standing).
#
# WHICH ACTION WEARS WHICH TOOL (WEAR_ACTION): the name a work is called by (WorkActions / CharacterAnimator.WORK) -> the tool in the hands it wears.
# Tools without wear (the seed bag, the fire starter, the basket) are listed in ToolConfig.no_wear.

const ToolConfig = preload("res://scripts/tool_config.gd")

const WEAR_ACTION: Dictionary = {
	&"chop": &"axe", &"delimb": &"axe",
	&"hammer": &"hammer", &"dismantle": &"hammer",
	&"quarry": &"pickaxe", &"mining": &"pickaxe",
	&"dig": &"shovel",
	&"till": &"hoe",
	&"harvest": &"sickle",
	&"scoop": &"bucket",
}

static func cfg() -> Resource:
	return ToolConfig.cfg()

# Does this kind of thing wear at all?
static func tracks(kind: StringName) -> bool:
	return cfg().max_durability.has(kind) and not cfg().no_wear.has(kind)

static func max_of(kind: StringName) -> int:
	return int(cfg().max_durability.get(kind, 0))

# A durability as stored: -1 (new) becomes the maximum; anything is kept inside 0 .. max.
static func norm(kind: StringName, dur: int) -> int:
	if not tracks(kind):
		return -1
	if dur < 0:
		return max_of(kind)
	return clampi(dur, 0, max_of(kind))

static func fraction(kind: StringName, dur: int) -> float:
	if not tracks(kind):
		return 1.0
	return float(norm(kind, dur)) / float(maxi(1, max_of(kind)))

# 0 .. 100 for the hover line.
static func percent(kind: StringName, dur: int) -> int:
	return int(round(fraction(kind, dur) * 100.0))

static func is_worn_out(kind: StringName, dur: int) -> bool:
	return tracks(kind) and norm(kind, dur) <= 0

# At or below the repair line (15 %): the tool wants mending.
static func needs_repair(kind: StringName, dur: int) -> bool:
	return tracks(kind) and fraction(kind, dur) <= float(cfg().repair_fraction) + 0.00001

# A colonist may take it for a new job (not worn, not at the repair line).
static func usable(kind: StringName, dur: int) -> bool:
	return not tracks(kind) or not needs_repair(kind, dur)

# The Smith mends tools below this fraction (50 %).
static func smith_wants(kind: StringName, dur: int) -> bool:
	return tracks(kind) and fraction(kind, dur) < float(cfg().smith_fraction) - 0.00001

# One tick of wear: the new durability.
static func worn(kind: StringName, dur: int, ticks: int = 1) -> int:
	if not tracks(kind):
		return -1
	return maxi(0, norm(kind, dur) - ticks * int(cfg().wear_per_tick))

# "Axe 63%" for a tool that wears, the plain name for the rest. The pickaxe says so when it is wearing out or worn out ("Pickaxe 14% (wearing out)").
static func label(kind: StringName, name_text: String, dur: int) -> String:
	if not tracks(kind):
		return name_text
	return "%s %d%%%s" % [name_text, percent(kind, dur), wear_note(kind, dur)]

# The pickaxe's warning beside its percent (the other tools show only the number): " (wearing out)" at the repair line, " (worn out)" at 0.
static func wear_note(kind: StringName, dur: int) -> String:
	if kind != &"pickaxe" or not tracks(kind):
		return ""
	if is_worn_out(kind, dur):
		return " (worn out)"
	if needs_repair(kind, dur):
		return " (wearing out)"
	return ""

# The colour of a durability bar: yellow under 40 %, red at the repair line (15 %) and under, plain otherwise.
static func bar_color(kind: StringName, dur: int) -> Color:
	var f: float = fraction(kind, dur)
	if f <= float(cfg().repair_fraction) + 0.00001:
		return Color(0.88, 0.25, 0.22)
	if f < 0.4:
		return Color(0.95, 0.8, 0.25)
	return Color(0.55, 0.78, 0.45)

# The pickaxe's wear per dug mine cell / per finished quarry charge (ToolConfig).
static func dig_wear() -> int:
	return int(cfg().mine_dig_wear)

static func quarry_wear() -> int:
	return int(cfg().quarry_wear)

# The tool an action wears (&"" for none).
static func tool_of_action(action: StringName) -> StringName:
	return WEAR_ACTION.get(action, &"")

# "the axe is worn out" and the like: the plain lower-case name.
static func plain_name(kind: StringName) -> String:
	return String(kind).replace("_", " ")

static func capital(kind: StringName) -> String:
	var s: String = plain_name(kind)
	return s.substr(0, 1).to_upper() + s.substr(1)
