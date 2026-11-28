class_name IslandFit
extends RefCounted

# FITS THE WORLD TO THE ISLAND: whatever was placed in the scene (or by the opening) where the ocean now is, or, for a building, within one cell of it, is moved to the nearest land
# cell that is free (the same ring search the items use) rather than deleted. Returns the list of what moved: [{"name", "from", "to", "why"}] (the game prints it once).
# The people (the player, the colonists), the camera, the water, the ships and boats (the scheduled ship and the player's own vessels, voyage.gd), the markers and the clay deposits (they lie ON the stream's bank cells on purpose) are not touched.

const WaterMap = preload("res://scripts/water_map.gd")
const GroundPlacement = preload("res://scripts/ground_placement.gd")

const SKIP_NAMES: Array = ["Ground", "WaterLayer", "Camera2D", "MainCharacter", "Colony", "BuildMode", "DayNightTint", "ShipLanding", "Gangplank", "Ship", "Rowboat", "ShipDock", "BoardingPoint", "LandingPoint", "PlankYard", "GameClock", "ClockHud", "Hud", "WorkProgress", "OpeningHints", "GrassField", "BerryField"]
const BUILDING_GROUPS: Array = ["buildings", "storages", "sawmills", "pit_saws"]

static func fit(root: Node) -> Array:
	var moved: Array = []
	if not WaterMap.active:
		return moved
	var tree: SceneTree = root.get_tree()
	for child in root.get_children():
		if not (child is Node2D) or SKIP_NAMES.has(String(child.name)) or child is TileMapLayer or child.is_in_group("colonists") or child.is_in_group("player") or child.is_in_group("pier_posts") or child.is_in_group("player_vessels") or child.is_in_group("bodies") or child is ClayDeposit:
			continue
		var node: Node2D = child
		var p: Vector2 = node.global_position
		if p.x >= 1500.0 or p.y >= 1500.0 or p.x < -1500.0:
			continue
		var cell: Vector2i = WaterMap.tile_of(p)
		var building: bool = false
		for g in BUILDING_GROUPS:
			if node.is_in_group(g):
				building = true
		var why: String = ""
		var kind: int = WaterMap.kind_at_tile(cell)
		if WaterMap.is_water(cell) and kind != WaterMap.SHALLOW:
			why = "in the ocean"
		elif building and WaterMap.cell_near_ocean(cell, 1):
			why = "within a cell of the ocean"
		elif kind == WaterMap.SHALLOW:
			why = "in the creek"
		if why == "":
			continue
		var to: Vector2 = _nearest_land(tree, p, building)
		if to == Vector2.INF:
			moved.append({"name": String(node.name), "from": p, "to": p, "why": why + " (no free land found: left where it is)"})
			continue
		node.global_position = to
		moved.append({"name": String(node.name), "from": p, "to": to, "why": why})
	return moved

static func _nearest_land(tree: SceneTree, near: Vector2, building: bool) -> Vector2:
	var step: float = 8.0
	var ring: int = 0
	while float(ring) * step <= 640.0:
		var radius: float = float(ring) * step
		var count: int = 1 if ring == 0 else maxi(8, int(ceil(TAU * radius / 12.0)))
		for k in count:
			var angle: float = TAU * float(k) / float(count)
			var p: Vector2 = (near + Vector2.from_angle(angle) * radius).round()
			var cell: Vector2i = WaterMap.tile_of(p)
			if WaterMap.kind_at_tile(cell) != WaterMap.LAND:
				continue
			if WaterMap.cell_near_ocean(cell, 2 if building else 1):
				continue
			if GroundPlacement.is_free(tree, p, Vector2(32, 16) if building else Vector2(14, 10), Rect2(0, 0, 640, 640)):
				return p
		ring += 1
	return Vector2.INF
