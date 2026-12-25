extends AudioStreamPlayer

signal changed

const Link = preload("res://core/link/link.gd")
const Sentence = preload("res://core/voice/speaker.gd").Sentence
const MIX_RATE := 24000
const MAX_BYTES := MIX_RATE * 2 * 8
static var _serial := 0
var voice := ""
var unavailable := ""
var _receipt := ""
var _sample: Sentence
var _link: Link
var _timer := Timer.new()


func setup(link: Link) -> void:
	_link = link
	bus = &"Voice"
	add_child(_timer)
	_timer.one_shot = true
	_timer.timeout.connect(func() -> void:
		if voice:
			_fail()
		else:
			unavailable = ""
			changed.emit())
	finished.connect(cancel.bind(false))
	link.received.connect(_receive)
	link.pcm.connect(_chunk)


func _exit_tree() -> void:
	if _link:
		if _link.received.is_connected(_receive):
			_link.received.disconnect(_receive)
		if _link.pcm.is_connected(_chunk):
			_link.pcm.disconnect(_chunk)


func toggle(next: String) -> void:
	var same := voice == next
	cancel()
	if same:
		return
	_serial += 1
	_receipt = "preview-%d" % _serial
	voice = next
	_timer.start(10)
	_link.send({"v":1, "type":"speech.preview", "confirm_id":_receipt, "voice":voice})
	changed.emit()


func cancel(notify_host := true) -> void:
	if voice.is_empty() and unavailable.is_empty():
		return
	var pending := not _receipt.is_empty()
	_receipt = ""
	voice = ""
	unavailable = ""
	_sample = null
	_timer.stop()
	stop()
	stream = null
	if pending and notify_host and _link.state == Link.State.READY:
		_link.send({"v":1, "type":"speech.stop"})
	changed.emit()


func _fail() -> void:
	var failed_voice := voice
	cancel()
	unavailable = failed_voice
	_timer.start(1.8)
	changed.emit()


func _receive(frame: Dictionary) -> void:
	if frame.type != "speech.preview.audio" or _receipt.is_empty() or frame.get("confirm_id") != _receipt:
		return
	if not frame.final:
		_sample = Sentence.new()
		_sample.id = frame.sentence_id
		return
	if not str(frame.get("error", "")).is_empty() or not _sample or _sample.id != frame.sentence_id or _sample.data.is_empty():
		_fail()
		return
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.data = _sample.data
	_sample = null
	_receipt = ""
	_timer.stop()
	stream = wav
	play()


func _chunk(packet: PackedByteArray) -> void:
	if _sample:
		_sample.chunk(packet)
		if _sample.data.size() > MAX_BYTES:
			_fail()
