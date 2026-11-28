extends RefCounted

# Microseconds and call counts per timed function (the wrappers make_copy.py adds in the measuring copy). Off until a measurement switches it on.

static var on: bool = false
static var total: Dictionary = {}
static var calls: Dictionary = {}

static func add(key: String, us: int) -> void:
	if on:
		total[key] = int(total.get(key, 0)) + us
		calls[key] = int(calls.get(key, 0)) + 1

static func start() -> void:
	total = {}
	calls = {}
	on = true

# {key: [ms per frame, calls per frame]} over `frames` frames.
static func stop(frames: int) -> Dictionary:
	on = false
	var out: Dictionary = {}
	for key in total:
		out[key] = [snappedf(float(total[key]) / 1000.0 / maxf(1.0, frames), 0.0001), snappedf(float(calls[key]) / maxf(1.0, frames), 0.01)]
	return out
