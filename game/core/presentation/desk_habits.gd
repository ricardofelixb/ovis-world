extends RefCounted

## Context-weighted, anti-repetitive desk habit scheduler for seated agents.
## Pure logic so both local ambient loops and future external directors can
## drive the same Cast habit poses.

const HABITS: Array[StringName] = [&"glance", &"stretch", &"coffee", &"cigar"]
const DURATIONS: Dictionary[StringName, float] = {
	&"glance": 2.6,
	&"stretch": 3.4,
	&"coffee": 4.2,
	&"cigar": 54.0,
}
const BASE_WEIGHTS: Dictionary[StringName, float] = {
	&"glance": 4.0,
	&"stretch": 3.0,
	&"coffee": 2.2,
	&"cigar": 0.55,
}
const COOLDOWNS: Dictionary[StringName, float] = {
	&"glance": 18.0,
	&"stretch": 35.0,
	&"coffee": 75.0,
	&"cigar": 240.0,
}
const FINISH_WORK_MIN := 30.0
const FINISH_WINDOW := 90.0

var active: StringName = &""
var elapsed := 0.0
var duration := 0.0
var side := 1
var wait_remaining := 24.0

var _clock := 0.0
var _last_habit: StringName = &""
var _last_at: Dictionary[StringName, float] = {}
var _affinity: Dictionary[StringName, float] = {}
var _after_finish := false
var _finish_left := 0.0
var _finish_nudged := false
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	configure("")


func configure(agent_key: String, salt := 0) -> void:
	active = &""
	elapsed = 0.0
	duration = 0.0
	_clock = 0.0
	_last_habit = &""
	_last_at.clear()
	_after_finish = false
	_finish_left = 0.0
	_finish_nudged = false
	var key_hash := agent_key.hash()
	# Personality stays stable for a given agent key while schedule timing
	# desynchronizes across desks and sessions.
	var trait_rng := RandomNumberGenerator.new()
	trait_rng.seed = int(key_hash) ^ 0x51a7c3
	_affinity = {
		&"glance": trait_rng.randf_range(0.75, 1.35),
		&"stretch": trait_rng.randf_range(0.7, 1.4),
		&"coffee": trait_rng.randf_range(0.6, 1.65),
		&"cigar": trait_rng.randf_range(0.3, 1.9),
	}
	var run_salt := salt if salt != 0 else int(Time.get_ticks_usec())
	_rng.seed = int(key_hash) ^ (run_salt * 2654435761)
	side = -1 if _rng.randi() % 2 == 0 else 1
	wait_remaining = _next_wait(&"idle", true)


func note_finish(worked_seconds: float) -> void:
	if worked_seconds < FINISH_WORK_MIN:
		return
	_after_finish = true
	_finish_left = FINISH_WINDOW
	_finish_nudged = false


func cancel() -> void:
	if active != &"":
		# Record a habit once it has visibly started so interrupting a cigar
		# even early in its raise still enforces its cooldown.
		if elapsed >= 0.05:
			_last_habit = active
			_last_at[active] = _clock
		active = &""
		elapsed = 0.0
		duration = 0.0
		wait_remaining = maxf(wait_remaining, _rng.randf_range(8.0, 22.0))


func force_habit(habit: StringName, look_side := 0) -> void:
	if not DURATIONS.has(habit):
		cancel()
		return
	active = habit
	elapsed = 0.0
	duration = DURATIONS[habit]
	side = look_side if look_side in [-1, 1] else (-1 if _rng.randi() % 2 == 0 else 1)


func weight_for(habit: StringName, state: StringName, hour: float, after_finish: bool) -> float:
	if not BASE_WEIGHTS.has(habit):
		return 0.0
	var weight: float = BASE_WEIGHTS[habit] * _affinity.get(habit, 1.0)
	if state == &"working":
		match habit:
			&"coffee": weight *= 0.55
			&"glance": weight *= 0.35
			_: return 0.0
	elif state != &"idle":
		return 0.0
	var h := fposmod(hour, 24.0)
	if h >= 6.0 and h < 11.5:
		if habit == &"coffee":
			weight *= 1.9
		elif habit == &"cigar":
			weight *= 0.2
	elif h >= 19.5 or h < 5.0:
		if habit == &"cigar":
			weight *= 2.6
		elif habit == &"coffee":
			weight *= 0.72
		elif habit == &"stretch":
			weight *= 1.25
	else:
		if habit == &"cigar":
			weight *= 0.85
	if after_finish:
		match habit:
			&"cigar": weight *= 3.4
			&"stretch": weight *= 2.2
			&"coffee": weight *= 1.3
	return weight


# Only a natural finish lets the cast leave a dissipating trail behind.
func advance(delta: float, state: StringName, hour: float, speaking: bool, busy_output: bool, defer_start := false) -> bool:
	if delta <= 0.0:
		return false
	_clock += delta
	if speaking or busy_output or state not in [&"idle", &"working"]:
		cancel()
		return false
	# Only spend the post-finish breather window once the pet is actually idle
	# and able to roll a break.
	if _after_finish and state == &"idle":
		if not _finish_nudged and active == &"":
			_finish_nudged = true
			wait_remaining = minf(wait_remaining, _rng.randf_range(6.0, 18.0))
		_finish_left -= delta
		if _finish_left <= 0.0:
			_after_finish = false
			_finish_nudged = false
	if active != &"":
		if weight_for(active, state, hour, _after_finish) <= 0.0:
			cancel()
			return false
		elapsed += delta
		if elapsed >= duration:
			_last_habit = active
			_last_at[active] = _clock
			_after_finish = false
			_finish_left = 0.0
			_finish_nudged = false
			active = &""
			elapsed = 0.0
			duration = 0.0
			wait_remaining = _next_wait(state, false)
			return true
		return false
	if defer_start:
		return false
	wait_remaining -= delta
	if wait_remaining > 0.0:
		return false
	var next := _pick(state, hour)
	if next != &"":
		force_habit(next)
		if next == &"cigar":
			duration = _rng.randf_range(48.0, 66.0)
	else:
		wait_remaining = _rng.randf_range(6.0, 14.0)
	return false


func _pick(state: StringName, hour: float) -> StringName:
	var candidates: Array[StringName] = []
	var weights: Array[float] = []
	var total := 0.0
	for habit: StringName in HABITS:
		if not _ready_for(habit):
			continue
		var w := weight_for(habit, state, hour, _after_finish)
		if w <= 0.0:
			continue
		if habit == _last_habit:
			continue
		candidates.append(habit)
		weights.append(w)
		total += w
	# If every alternative is still cooling down, wait rather than repeating the
	# previous habit back to back.
	if candidates.is_empty() or total <= 0.0:
		return &""
	var roll := _rng.randf() * total
	var acc := 0.0
	for i in candidates.size():
		acc += weights[i]
		if roll <= acc:
			return candidates[i]
	return candidates[-1]


func _ready_for(habit: StringName) -> bool:
	if not _last_at.has(habit):
		return true
	return _clock - _last_at[habit] >= COOLDOWNS.get(habit, 0.0)


func _next_wait(state: StringName, initial: bool) -> float:
	if initial:
		return _rng.randf_range(14.0, 54.0)
	if state == &"working":
		return _rng.randf_range(38.0, 105.0)
	# Bimodal timing avoids a predictable cadence: mostly calm pauses with an
	# occasional short natural follow-up beat.
	if _rng.randf() < 0.2:
		return _rng.randf_range(5.0, 13.0)
	return _rng.randf_range(22.0, 68.0)
