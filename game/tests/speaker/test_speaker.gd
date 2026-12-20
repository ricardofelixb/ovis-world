extends "res://tests/case.gd"

const Speaker = preload("res://core/voice/speaker.gd")


const MS := 48 # bytes of mono s16 at 24 kHz


func _packet(id: int, seq: int, pcm: PackedByteArray) -> PackedByteArray:
	var packet := PackedByteArray()
	packet.resize(16)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, id)
	packet.encode_u32(8, seq)
	packet.encode_u32(12, 2)
	return packet + pcm


func test_first_sentence_keeps_quiet_onset_and_pauses_across_packets() -> void:
	var speaker := Speaker.new()
	var frame := {"sentence_id":7, "text":"First.", "final":false, "more":true}
	speaker.sentence(frame)
	var item := speaker.queue[0]
	var preview := Speaker.Sentence.new()
	preview.id = 7
	var pcm := PackedByteArray()
	pcm.resize(500 * MS)
	pcm.encode_s16(4 * MS, 31) # Brief synthesizer startup transient.
	pcm.encode_s16(95 * MS, -4)
	pcm.encode_s16(140 * MS, -11) # Quiet attack, well below the mouth threshold.
	pcm.encode_s16(250 * MS, 1800)
	pcm.encode_s16(485 * MS, 2000)
	var first := _packet(7, 0, pcm.slice(0, 140 * MS - 2))
	speaker.chunk(first)
	preview.chunk(first)
	check(item.cursor == 0 and item.data.size() < 80 * MS, "bound pending preroll before final")
	var next := _packet(7, 1, pcm.slice(140 * MS - 2, 140 * MS + 2))
	speaker.chunk(next.slice(0, -1))
	speaker.chunk(_packet(7, 2, pcm))
	speaker.chunk(_packet(8, 1, pcm))
	check(item.seq == 1, "odd, out-of-order and foreign PCM cannot decide the onset")
	speaker.chunk(next)
	preview.chunk(next)
	check(item.data == pcm.slice(80 * MS, 140 * MS + 2), "retain 60 ms before the first quiet sample")
	var tail := _packet(7, 2, pcm.slice(140 * MS + 2))
	speaker.chunk(tail)
	preview.chunk(tail)
	check(preview.data == pcm, "previews retain every sample")
	check(item.data == pcm.slice(80 * MS) and item.cursor == 0, "caption and mouth start at the retained PCM")
	frame.final = true
	speaker.sentence(frame)
	speaker.chunk(_packet(7, 3, pcm))
	check(item.data == pcm.slice(80 * MS), "no late PCM after final")
	speaker.queue.pop_front() # Playback can drain before the next header arrives.
	speaker.sentence({"sentence_id":8, "text":"Second.", "final":false})
	speaker.chunk(_packet(8, 0, pcm))
	check(speaker.queue[0].data == pcm, "later sentences retain their spacing")
	speaker.free()


func test_mouth_uses_only_the_samples_in_this_window() -> void:
	var window := PackedVector2Array()
	window.resize(480)
	check(Speaker.envelope(window) == Vector2.ZERO, "silence closes the jaw")
	var bands := {}
	for hz: int in [200, 650, 1400, 3400]:
		for i in window.size():
			window[i] = Vector2.ONE * 0.1 * sin(TAU * hz * i / 24000.0)
		var pose := Speaker.envelope(window)
		check(pose.x > 0.2 and pose.x <= 1, "audible energy opens the jaw")
		bands[pose.y] = true
	check(bands.size() == 4, "equal-energy tones select distinct visemes")
	window.fill(Vector2.ZERO)
	check(Speaker.envelope(window) == Vector2.ZERO, "no text-driven movement during pauses")
