extends AudioStreamPlayer

signal tick
signal limit_reached
signal countdown_changed(seconds_left: int)

const RATE := 16000
const MAX_SECONDS := 300
const LIMIT := RATE * MAX_SECONDS
const WARNING_SECONDS := 30
var samples := 0
var recording := false
var _glyph: Control
var stereo_indicator: Label3D
var _capture := AudioEffectCapture.new()
var _pcm := PackedByteArray()
var _phase := 0
var _sum := 0.0
var _count := 0
var _deadline := 0
var _countdown := 0
# An external take uses the same indicator, deadline and WAV encoder, but
# must never open AudioStreamMicrophone or read the shared Record bus.
var external_input := false


func setup(glyph: Control, source: AudioStream = AudioStreamMicrophone.new()) -> void:
	_glyph = glyph
	_glyph.hide()
	_glyph.visibility_changed.connect(func() -> void:
		if recording and not _glyph.is_visible_in_tree():
			finish(true))
	stream = source
	_capture.buffer_length = 1.0
	set_process(false)


func indicator_visible() -> bool:
	if stereo_indicator != null:
		return is_instance_valid(stereo_indicator) and stereo_indicator.is_visible_in_tree() and stereo_indicator.text.begins_with("MIC")
	return _glyph.is_visible_in_tree()


func start() -> void:
	if recording:
		return
	_glyph.show()
	if not indicator_visible():
		return
	if not external_input:
		var index := AudioServer.get_bus_index(&"Record")
		if index < 0:
			index = AudioServer.bus_count
			AudioServer.add_bus()
			AudioServer.set_bus_name(index, &"Record")
		AudioServer.set_bus_mute(index, true)
		bus = &"Record"
		AudioServer.add_bus_effect(index, _capture, 0)
		_capture.clear_buffer()
	_phase = 0
	_sum = 0
	_count = 0
	_countdown = 0
	_deadline = Time.get_ticks_msec() + MAX_SECONDS * 1000
	recording = true
	tick.emit()
	if recording and not external_input and stream:
		play()
	set_process(true)


func _process(_delta: float) -> void:
	var count := 0 if external_input else _capture.get_frames_available()
	if count > 0:
		feed(_capture.get_buffer(count), roundi(AudioServer.get_mix_rate()))
	if expired():
		limit_reached.emit()
		if recording:
			finish(true)
	else:
		_update_countdown()


func expired() -> bool:
	return recording and (samples >= LIMIT or Time.get_ticks_msec() >= _deadline)


func remaining_seconds() -> int:
	if not recording:
		return 0
	var sample_ms := ceili(maxi(0, LIMIT - samples) * 1000.0 / RATE)
	var wall_ms := maxi(0, _deadline - Time.get_ticks_msec())
	return ceili(mini(sample_ms, wall_ms) / 1000.0)


func countdown_seconds() -> int:
	return _countdown


func _update_countdown() -> void:
	if not recording:
		return
	var left := remaining_seconds()
	var shown := left if left > 0 and left <= WARNING_SECONDS else 0
	if shown != _countdown:
		_countdown = shown
		countdown_changed.emit(shown)


func feed_pcm(bytes: PackedByteArray) -> bool:
	if not recording or not external_input or bytes.size() % 2 or bytes.size() > (LIMIT - samples) * 2:
		return false
	_pcm.append_array(bytes)
	samples += bytes.size() / 2
	return not expired()


# Average the stereo input over each output sample, retaining fractional
# position across pulls (including at 44.1 kHz).
func feed(frames: PackedVector2Array, mix_rate: int) -> void:
	if not recording or not indicator_visible() or mix_rate <= 0:
		return
	if external_input:
		return
	var room := LIMIT - samples
	if room <= 0:
		return
	var expected := mini(room, mini(frames.size(), (_phase + frames.size() * RATE) / mix_rate))
	var write := _pcm.size()
	if expected > 0:
		_pcm.resize(write + expected * 2)
	for frame in frames:
		if samples >= LIMIT:
			break
		_sum += (frame.x + frame.y) * 0.5
		_count += 1
		_phase += RATE
		if _phase >= mix_rate:
			_phase -= mix_rate
			var value := roundi(clampf(_sum / _count, -1, 1) * 32767)
			_pcm.encode_s16(write, value)
			write += 2
			samples += 1
			_sum = 0
			_count = 0
	if write != _pcm.size():
		_pcm.resize(write)
	if not expired():
		_update_countdown()


func finish(cancel := false) -> PackedByteArray:
	var wav := PackedByteArray()
	if not recording:
		return wav
	set_process(false)
	if not external_input:
		stop()
		AudioServer.remove_bus_effect(AudioServer.get_bus_index(&"Record"), 0)
		_capture.clear_buffer()
	external_input = false
	recording = false
	_countdown = 0
	_glyph.hide()
	tick.emit()
	if not cancel and samples >= 3200:
		wav = "RIFF....WAVEfmt ....................data....".to_ascii_buffer()
		wav.encode_u32(4, 36 + _pcm.size())
		wav.encode_u32(16, 16)
		wav.encode_u16(20, 1)
		wav.encode_u16(22, 1)
		wav.encode_u32(24, RATE)
		wav.encode_u32(28, RATE * 2)
		wav.encode_u16(32, 2)
		wav.encode_u16(34, 16)
		wav.encode_u32(40, _pcm.size())
		wav.append_array(_pcm)
	_pcm.clear()
	samples = 0
	return wav


func _exit_tree() -> void:
	finish(true)
