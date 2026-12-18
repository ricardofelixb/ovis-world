extends AudioStreamPlayer

const Director = preload("audio_director.gd")
const RATE := 22050
var _slide: AudioStreamWAV
var _latch: AudioStreamWAV


func _init(duration: float) -> void:
	bus = &"Foley"
	volume_db = -16
	_slide = _render(duration, false)
	_latch = _render(.16, true)


func slide(duration: float) -> void:
	_sound(_slide, _slide.get_length() / duration)


func latch() -> void:
	_sound(_latch, 1.0)


func _sound(clip: AudioStreamWAV, pitch: float) -> void:
	stream = clip
	pitch_scale = pitch
	if Director.has_output():
		play()


# Linked motor winding, independent low-passed roller noise on either side.
# The latch is a short sprung knock with a much faster click on top.
static func _render(duration: float, catch: bool) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 43
	var pcm := PackedByteArray()
	var frames := roundi(duration * RATE)
	pcm.resize(frames * 4)
	var rails := Vector2.ZERO
	var phase := 0.0
	for i in frames:
		var t := float(i) / RATE
		var speed := sin(PI * t / duration)
		phase += TAU * (76 + 46 * speed) / RATE
		var body := (.17 * sin(phase) + .055 * sin(phase * 2.02)) * speed * speed
		var air := .66 * speed
		if catch:
			body = smoothstep(0, .003, t) * exp(-42 * t) * (.62 * sin(720 * t) + .21 * sin(1910 * t))
			air = smoothstep(0, .001, t) * exp(-135 * t)
		for channel in 2:
			rails[channel] = lerpf(rails[channel], rng.randf_range(-1, 1), .48 if catch else .12)
			pcm.encode_s16(i * 4 + channel * 2, roundi(22000 * (body + rails[channel] * air)))
	var clip := AudioStreamWAV.new()
	clip.format = AudioStreamWAV.FORMAT_16_BITS
	clip.stereo = true
	clip.mix_rate = RATE
	clip.data = pcm
	return clip
