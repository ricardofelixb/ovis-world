extends AudioStreamPlayer3D

signal source_lost

const Occlusion = preload("res://core/audio/occlusion.gd")
const Sheep = preload("res://characters/sheep/sheep_brain.gd")
const Cast = preload("res://characters/cast/cast.gd")
const DeskMiniature = preload("res://core/presentation/desk_miniature.gd")
const OFF_AXIS_DB := -3.5
const WINDOW := 480 # 20 ms, mono s16 at 24 kHz
const WINDOW_SECONDS := WINDOW / 24000.0
const PREROLL := 3 * WINDOW # 60 ms
const MIX_BURST := 5 * WINDOW # 100 ms covers the mixer's 4096 output frames
const MAX_TRIM := 40 * WINDOW # 800 ms

class SpeechPose:
	var energy := 0.0
	# RMS-scaled amplitudes: rounded, open, spread, fricative.
	var bands := Vector4.ZERO
	var press := 0.0

	func advance(target: SpeechPose, delta: float) -> void:
		var attack := 1.0 - exp(-delta / .030)
		var release := 1.0 - exp(-delta / .070)
		energy = lerpf(energy, target.energy, attack if target.energy > energy else release)
		for i in 4:
			var weight := attack if target.bands[i] > bands[i] else release
			bands[i] = lerpf(bands[i], target.bands[i], weight)
		# A sudden trough outruns the releasing jaw. Press only until it catches up.
		var dip := smoothstep(.16, .55, energy - target.energy)
		press = lerpf(press, dip, attack if dip > press else release)
		if energy < .002:
			energy = 0.0
			bands = Vector4.ZERO
			press = 0.0

	# The mixer can advance several windows at once. Ease the resulting pose
	# once per render tick, carrying its closure instead of detecting a new dip.
	func follow(pose: SpeechPose, delta: float) -> void:
		var weight := 1.0 - exp(-delta / .025) if pose.energy > 0 else 1.0
		energy = lerpf(energy, pose.energy, weight)
		bands = bands.lerp(pose.bands, weight)
		press = lerpf(press, pose.press, weight)

	func width() -> float:
		return clampf(bands.z + bands.w - bands.x - .3 * bands.y, -1, 1) * (1.0 - press)

	func opening() -> float:
		# Teeth nearly meet on fricatives, even when the hiss is loud.
		return clampf(.8 * energy + .2 * bands.y - .55 * bands.w, 0, 1) * (1.0 - press)


class Sentence:
	var id: int
	var text: String
	var error := ""
	var seq := 0
	var data := PackedByteArray()
	var cursor := 0
	var final := false
	var hold := 0.0

	func chunk(packet: PackedByteArray) -> void:
		if final or packet.size() <= 16 or packet.size() % 2 != 0 \
			or packet.decode_u32(0) != 1 or packet.decode_u32(12) != 2 \
			or packet.decode_u32(4) != id or packet.decode_u32(8) != seq:
			return
		seq += 1
		data.append_array(packet.slice(16))

# The mixer can outlive the entire world. Keep only weak references, and
# bound the backlog even if the audio device stops mixing altogether.
const MAX_RETIRING := 32
static var _retiring: Array[WeakRef] = []

var queue: Array[Sentence] = []
var roaming_source: WeakRef:
	set(value):
		# A confirmed session can move desks without ending the reply.
		if roaming_source and (not value or roaming_source.get_ref() != value.get_ref()):
			_reset_mouth(true)
		roaming_source = value
var zone_send: Callable
var _continuation := false
var _lead_in: Sentence
var _trimmed := 0
var _lead_wait := 0.0
var _playback: AudioStreamGeneratorPlayback
var _capacity := 0
var _poses: Array[SpeechPose] = []
var _pose_elapsed := 0.0
var _voice := SpeechPose.new()
var _display := SpeechPose.new()
var _silence := SpeechPose.new()
var _fade: Tween
var _filter: AudioEffectLowPassFilter
var _room: AudioEffectReverb
var _acoustics_active := false
var _cached_actor_id := 0
var _cached_jaw_bone := -1
var _ears: AudioEffectDelay
var _shadow: AudioEffectDelay
var _sample_buf := PackedVector2Array()
static var _hann := PackedFloat32Array()
static var _bitrev := PackedInt32Array()


func mount() -> void:
	bus = &"Reply"
	var reply := AudioServer.get_bus_index(bus)
	_filter = AudioServer.get_bus_effect(reply, 0) as AudioEffectLowPassFilter
	_room = AudioServer.get_bus_effect(reply, 1) as AudioEffectReverb
	_ears = AudioServer.get_bus_effect(reply, 2) as AudioEffectDelay
	_shadow = AudioServer.get_bus_effect(reply, 3) as AudioEffectDelay
	unit_size = 1.5
	max_db = 0
	# Keep Godot's stereo panning, but bound distance loss in _process.
	attenuation_model = ATTENUATION_DISABLED
	attenuation_filter_db = 0.0
	emission_angle_enabled = true
	emission_angle_degrees = 75.0
	emission_angle_filter_attenuation_db = OFF_AXIS_DB
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = 24000
	# The mixer can consume 4096 output frames (~93 ms) in one burst.
	# Fill ahead without waiting for the ring to fill before starting.
	generator.buffer_length = 0.16
	stream = generator


func sentence(frame: Dictionary) -> void:
	var id: int = frame.sentence_id
	if queue.is_empty() or queue[-1].id != id:
		var item := Sentence.new()
		item.id = id
		item.text = str(frame.text)
		queue.append(item)
		_lead_in = null if _continuation else item
		_trimmed = 0
		_lead_wait = 0.0
	var current := queue[-1]
	current.final = frame.final
	current.error = str(frame.get("error", ""))
	if current.final:
		_lead_in = null
		# The queue can drain between sentences of the same reply.
		_continuation = frame.get("more", false) and current.error.is_empty()
		if current.data.is_empty():
			current.hold = maxf(3.0, current.text.length() / 15.0)


func chunk(packet: PackedByteArray) -> void:
	if queue.is_empty():
		return
	var item := queue[-1]
	var start := item.data.size()
	item.chunk(packet)
	if item == _lead_in and item.data.size() > start:
		_trim_lead_in(item, start >> 1)


func _trim_lead_in(item: Sentence, start: int) -> void:
	var samples := item.data.size() >> 1
	var quiet := mini(samples, MAX_TRIM - _trimmed + PREROLL)
	for i in range(start, quiet):
		# Sampled s16 lead-ins peak at 31 in the first 10 ms, then fall
		# below 10. Stop permanently on even a single louder sample.
		var limit := 32 if _trimmed + i < WINDOW / 2 else 10
		if absi(item.data.decode_s16(i * 2)) > limit:
			quiet = i
			_lead_in = null
			break
	if _trimmed + quiet >= MAX_TRIM + PREROLL:
		_lead_in = null
	# Keep a mixer burst if already available, never wait for it. Remove
	# whole windows before playback so captions and poses share the cut.
	var cut := maxi(0, mini(quiet - PREROLL, samples - MIX_BURST))
	cut -= cut % WINDOW
	if cut:
		item.data = item.data.slice(cut * 2)
		_trimmed += cut


func interrupt() -> void:
	_lead_in = null
	_continuation = false
	queue.clear()
	_poses.clear()
	_pose_elapsed = 0.0
	_reset_mouth(true)
	if not playing:
		_release()
	elif not (_fade and _fade.is_running()):
		_fade = create_tween()
		# Fade at the bus. Player.stop() alone mixes another 512-frame ramp
		# after the deadline, even when called between output bursts.
		_fade.tween_method(_gain, 1.0, 0.0, 0.08)
		_fade.tween_callback(_release)


func _gain(value: float) -> void:
	AudioServer.set_bus_volume_linear(AudioServer.get_bus_index(bus), value)


static func _prune_retiring() -> void:
	_retiring = _retiring.filter(func(p: WeakRef) -> bool: return p.get_ref() != null)


static func retiring_playbacks() -> Array[WeakRef]:
	_prune_retiring()
	return _retiring.duplicate()


func _release() -> void:
	if _playback:
		# The stereo reverb keeps mixing after stop(). Keep its tail out of
		# Voice until the next sentence starts, including during previews.
		_gain(0.0)
		_prune_retiring()
		if _retiring.size() == MAX_RETIRING:
			_retiring.pop_front()
		_retiring.append(weakref(_playback))
	stop()
	_playback = null
	if _acoustics_active:
		_acoustics_active = false
		volume_db = 0.0
		_filter.cutoff_hz = 20500.0
		_room.wet = 0.03
		_room.room_size = 0.22
		_room.damping = 0.72
		_binaural(0.0)


func _exit_tree() -> void:
	_reset_mouth(true)
	_release()


func _reset_mouth(release_reply := false) -> void:
	_voice = SpeechPose.new()
	_display = SpeechPose.new()
	var actor: Node3D = roaming_source.get_ref() if roaming_source else null
	if actor and actor.is_node_ready():
		_mouth(actor, _display, false, release_reply)


func _position_voice(actor: Node3D) -> void:
	var head: Node3D
	var mouth := actor.global_position
	if actor is Sheep:
		var sheep := actor as Sheep
		head = sheep.gaze.posed_head
		var face := sheep.gaze.face
		var rig := face.get_parent() as Skeleton3D
		if actor.get_instance_id() != _cached_actor_id:
			_cached_actor_id = actor.get_instance_id()
			_cached_jaw_bone = rig.find_bone("DEF-jaw")
		if _cached_jaw_bone >= 0:
			mouth = rig.to_global(rig.get_bone_global_pose(_cached_jaw_bone).origin)
	else:
		# Both Cast and miniatures pose Head independently of the seat.
		head = actor.get_node_or_null(^"Head") as Node3D
		if actor is Cast:
			mouth = (actor as Cast).mouth_position()
		elif actor is DeskMiniature:
			mouth = (actor as DeskMiniature).mouth_position()
	# Mascots face local +Z, but Godot emits along -Z.
	var facing := head.global_basis if head else actor.global_basis
	global_transform = Transform3D(facing.orthonormalized() * Basis(Vector3.UP, PI), mouth)


func _mouth(actor: Node3D, pose: SpeechPose, addressing := false, release_reply := false) -> void:
	if actor is Sheep:
		var sheep := actor as Sheep
		if release_reply:
			sheep.reply.release()
		else:
			sheep.reply.speaking = addressing
		sheep.input.speaking_envelope = pose.opening()
		sheep.gaze.set_speaking(sheep.input.speaking_envelope, pose.bands, pose.press, sheep.session.reduced_motion)
	elif actor is Cast:
		var cast := actor as Cast
		if release_reply:
			cast.reply.release()
		else:
			cast.reply.speaking = addressing
		cast.set_speaking(pose.opening(), pose.width())
	elif actor is DeskMiniature:
		var mini := actor as DeskMiniature
		if release_reply:
			mini.reply.release()
		else:
			mini.reply.speaking = addressing
		mini.set_speaking(pose.opening(), pose.width())


# Leave queued speech mono. A quick turn must switch the leading ear
# together with the 3D pan, even while the generator buffer is full.
func _binaural(side: float) -> void:
	var left := maxf(0, side)
	var right := maxf(0, -side)
	_ears.tap1_delay_ms = left * .58
	_ears.tap2_delay_ms = right * .58
	_shadow.tap1_delay_ms = left * .05
	_shadow.tap2_delay_ms = right * .05


func _acoustics(eye: Camera3D, delta: float) -> void:
	var offset := global_position - eye.global_position
	_binaural(eye.global_basis.x.dot(offset.normalized()))
	# Ease into the mouth cone so a nod can't toggle the whole high shelf.
	var facing := global_basis.z.dot(offset.normalized())
	var edge := cos(deg_to_rad(emission_angle_degrees))
	emission_angle_filter_attenuation_db = OFF_AXIS_DB * (1.0 - smoothstep(-1.0, edge, facing))
	var far := smoothstep(unit_size, 12.0, offset.length())
	var barrier := Occlusion.between(eye.global_position, global_position)
	# Start in the right room, then ease changes as either endpoint moves.
	var blend := 1.0 - exp(-delta / 0.055) if _acoustics_active else 1.0
	_acoustics_active = true
	var leak := Occlusion.doorway_leak(eye.global_position, global_position, barrier)
	# Keep distant desks intelligible while giving the first steps more depth.
	var distance_loss := clampf(log(maxf(1.0, offset.length() / unit_size)) / log(8.0), 0.0, 1.0)
	volume_db = lerpf(volume_db, -6.0 * distance_loss + Occlusion.GAIN_DB[barrier] * (1.0 - leak), blend)
	# Horizontal azimuth only: looking down shouldn't put a voice behind us.
	var forward := -eye.global_basis.z
	var azimuth := Vector2(forward.x, forward.z).normalized().dot(Vector2(offset.x, offset.z).normalized())
	var rear := smoothstep(0.0, 1.0, -azimuth)
	var cutoff := lerpf(20500.0, 5500.0, far)
	cutoff = lerpf(cutoff, minf(cutoff, 11200.0), rear)
	var barrier_hz := lerpf(Occlusion.CUTOFF_HZ[barrier], cutoff, leak * 0.75)
	_filter.cutoff_hz = lerpf(_filter.cutoff_hz, minf(cutoff, barrier_hz), blend)
	_reflections(far, blend)


func _reflections(far: float, blend: float) -> void:
	var wet := lerpf(0.03, 0.10, far)
	var acoustics := Occlusion.room_acoustics(global_position)
	var size: float = acoustics.get("size", 0.22)
	var damping: float = acoustics.get("damping", 0.72)
	var wet_scale: float = acoustics.get("wet_scale", 1.0)
	wet *= wet_scale
	_room.room_size = lerpf(_room.room_size, size, blend)
	_room.damping = lerpf(_room.damping, damping, blend)
	if zone_send.is_valid():
		var send: float = zone_send.call(global_position)
		wet *= 1.0 + 0.35 * send
	_room.wet = lerpf(_room.wet, wet, blend)


func _process(delta: float) -> void:
	if queue.is_empty() or (_fade and _fade.is_running()):
		return
	var actor: Node3D = roaming_source.get_ref() if roaming_source else null
	var eye := get_viewport().get_camera_3d()
	if not actor or not actor.is_inside_tree() or actor.is_queued_for_deletion() or not eye:
		interrupt()
		source_lost.emit()
		return
	_position_voice(actor)
	_acoustics(eye, delta)
	var item := queue[0]
	if item == _lead_in and not item.data.is_empty():
		# A slow stream should not have to deliver the entire trim budget.
		_lead_wait += delta
		if _lead_wait < 0.16:
			return
		_lead_in = null
	if not playing and item.data.size() > 0:
		_gain(1.0)
		play()
		_playback = get_stream_playback() as AudioStreamGeneratorPlayback
		_capacity = _playback.get_frames_available()
	var buffered := _capacity - _playback.get_frames_available() if playing else 0
	# A mixer burst can cross several consonants. Finish each window in order,
	# excluding time already rendered on the old front or spent catching up.
	var remaining := delta
	while _poses.size() > ceili(buffered / float(WINDOW)):
		var step := maxf(0, WINDOW_SECONDS - _pose_elapsed)
		_voice.advance(_poses[0], step)
		_poses.pop_front()
		remaining = maxf(0, remaining - step)
		_pose_elapsed = 0.0
	while playing and _playback.can_push_buffer(WINDOW) and item.cursor < item.data.size():
		var count := mini(WINDOW, (item.data.size() - item.cursor) >> 1)
		if count < WINDOW and not item.final:
			break
		if _sample_buf.size() != WINDOW:
			_sample_buf.resize(WINDOW)
		for i in count:
			_sample_buf[i] = Vector2.ONE * (item.data.decode_s16(item.cursor) / 32768.0)
			item.cursor += 2
		for i in range(count, WINDOW):
			_sample_buf[i] = Vector2.ZERO
		_poses.append(envelope(_sample_buf))
		_playback.push_buffer(_sample_buf)
	if not _poses.is_empty():
		_pose_elapsed += remaining
	_voice.advance(_silence if _poses.is_empty() else _poses[0], remaining)
	_display.follow(_voice, delta)
	_mouth(actor, _display, playing and (not item.data.is_empty() or not item.final or queue.size() > 1))
	item.hold -= delta
	if item.final and item.cursor == item.data.size() and _poses.is_empty() and item.hold <= 0:
		queue.pop_front()
		if queue.is_empty():
			_reset_mouth()
			_release()


static func _ensure_fft_tables() -> void:
	if _hann.size() == WINDOW:
		return
	_hann.resize(WINDOW)
	_bitrev.resize(WINDOW)
	var j := 0
	for i in WINDOW:
		_hann[i] = 0.5 - 0.5 * cos(TAU * i / (WINDOW - 1))
		_bitrev[i] = j
		var bit := 256
		while j & bit:
			j ^= bit
			bit >>= 1
		j |= bit


# Real, Hann-windowed 20 ms input, zero-padded to a radix-two FFT.
static func envelope(samples: PackedVector2Array) -> SpeechPose:
	_ensure_fft_tables()
	var power := 0.0
	var bins := PackedVector2Array()
	bins.resize(512)
	for i in WINDOW:
		var sample := samples[i].x
		power += sample * sample
		bins[_bitrev[i]] = Vector2(sample * _hann[i], 0)
	var rms := sqrt(power / WINDOW)
	var pose := SpeechPose.new()
	if rms < 0.004:
		return pose
	pose.energy = minf(1, rms * 7)
	var span := 1
	while span < 512:
		for k in span:
			var w := Vector2.from_angle(-PI * k / span)
			for i in range(k, 512, 2 * span):
				var b := bins[i + span]
				var t := Vector2(b.x * w.x - b.y * w.y, b.x * w.y + b.y * w.x)
				bins[i + span] = bins[i] - t
				bins[i] += t
		span *= 2
	var power_by_band := Vector4.ZERO
	for i in range(3, 161): # 141 through 7500 Hz at 46.875 Hz per bin.
		var hz := i * 24000.0 / 512
		var band := 0 if hz < 550 else 1 if hz < 1150 else 2 if hz < 2600 else 3
		power_by_band[band] += bins[i].length_squared()
	# Partly compensate for the falloff of upper harmonics in voiced speech.
	var amplitudes := Vector4(1, 1.25, 1.6, 1.8)
	for i in 4:
		amplitudes[i] *= sqrt(power_by_band[i])
	pose.bands = amplitudes.normalized() * pose.energy
	return pose
