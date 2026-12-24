extends "res://tests/case.gd"

const Link = preload("res://core/link/link.gd")
var base := ProjectSettings.globalize_path("res://../contracts/ipc/v1/")
var frames: Array[Dictionary]


func _init() -> void:
	var golden: Array = JSON.parse_string(FileAccess.get_file_as_string(base + "golden.json"))
	frames.assign(golden)


func test_contract() -> void:
	var schema: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(base + "message.schema.json"))
	var variants: Array = schema.oneOf
	check(variants.size() == frames.size(), "all variants represented")
	for i in frames.size():
		var frame: Dictionary = frames[i]
		var variant: Dictionary = variants[i]
		var required: Array = variant.required
		check(str(frame.v) == str(schema.properties.v.const) and str(frame.type) == str(variant.properties.type.const), "type and version")
		check(frame.has_all(required), "required fields for %s" % frame.type)


func _dial(link: Link) -> WebSocketPeer:
	var server := TCPServer.new()
	check(server.listen(0, "127.0.0.1") == OK, "listen on loopback")
	var peer := WebSocketPeer.new()
	link.connect_local(server.get_local_port(), "test")
	for i in 500:
		link.poll()
		if server.is_connection_available():
			peer.accept_stream(server.take_connection())
		peer.poll()
		if peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
			break
		OS.delay_msec(1)
	server.stop()
	check(peer.get_ready_state() == WebSocketPeer.STATE_OPEN, "connected")
	return peer


func test_file_chunks_keep_their_place_between_frames() -> void:
	var link := Link.new()
	var peer := _dial(link)
	var events := []
	link.received.connect(func(frame: Dictionary) -> void: events.append(frame.type))
	link.file_chunk.connect(func(packet: PackedByteArray) -> void: events.append(packet))
	link.pcm.connect(func(_packet: PackedByteArray) -> void: events.append("pcm"))
	link.terminal_image.connect(func(_key: int, _image: Image) -> void: events.append("terminal image"))
	var chunk := "01000000050000000000000005000000".hex_decode() + "hello".to_utf8_buffer()
	peer.send(chunk)
	peer.send_text(JSON.stringify(frames[1]))
	peer.send_text(JSON.stringify({"v":1, "type":"desk.terminal.rows", "rows":[]}))
	peer.send(chunk)
	peer.send(chunk.slice(0, 16))
	peer.send_text(JSON.stringify({"v":1, "type":"file.end", "stream_id":5}))
	for i in 500:
		peer.poll()
		link.poll()
		if events.has("file.end"):
			break
		OS.delay_msec(1)
	check(events == ["welcome", "desk.terminal.rows", chunk, chunk.slice(0, 16), "file.end"],
		"chunks arrive whole, after the welcome and in order with the frames around them")
	link.stop()
	peer.close()


func test_terminal_images_and_speech_pcm_keep_wire_order() -> void:
	var link := Link.new()
	var peer := _dial(link)
	var events := []
	var audio := []
	link.pcm.connect(func(packet: PackedByteArray) -> void:
		events.append("pcm")
		audio.append(packet))
	link.received.connect(func(frame: Dictionary) -> void: events.append(frame.type))
	link.terminal_image.connect(func(key: int, image: Image) -> void:
		events.append(key)
		check(image.get_format() == Image.FORMAT_RGBA8, "RGBA8")
		if key == 42:
			check(image.get_data() == "ff00ff80".hex_decode(), "raw pixels")
		else:
			var expected := PackedByteArray()
			expected.resize(800)
			expected.fill(255)
			check(image.get_size() == Vector2i(10, 20) and image.get_data() == expected, "node:zlib pixels"))
	peer.send_text(JSON.stringify(frames[1]))
	var pcm := "01000000070000000000000002000000efbe".hex_decode()
	var raw := "010000002a0000000000000003000000010000000100000000000000ff00ff80".hex_decode()
	peer.send(raw.slice(0, 12))
	peer.send(raw.slice(0, 31))
	peer.send(raw)
	# node:zlib.deflateSync(Buffer.alloc(800, 255))
	peer.send("010000002b00000000000000030000000a0000001400000001000000789cfbff7f148c8251800b0000f8921d0e".hex_decode())
	peer.send_text(JSON.stringify({"v": 1, "type": "desk.terminal.rows", "rows": [], "images": [[43,2,0,0,0,1,1,0,0,10,20]]}))
	peer.send_text(JSON.stringify({"v":1, "type":"speech.preview.audio", "confirm_id":"preview", "sentence_id":7, "final":false}))
	peer.send(pcm)
	peer.send_text(JSON.stringify({"v":1, "type":"speech.preview.audio", "confirm_id":"preview", "sentence_id":7, "final":true}))
	for i in 500:
		peer.poll()
		link.poll()
		if events.count("speech.preview.audio") == 2:
			break
		OS.delay_msec(1)
	check(events == ["welcome", 42, 43, "desk.terminal.rows", "speech.preview.audio", "pcm", "speech.preview.audio"],
		"images precede their patch and PCM follows its header even when queued behind that patch")
	check(audio == [pcm], "only unchanged speech reaches the speaker")
	check(Link._is_terminal_frame('{"v":1,"type":"desk.terminal.rows","rows":[]}')
		and Link._is_terminal_frame('{"v":1,"type":"desk.terminal.grid","cols":1,"rows":1}')
		and not Link._is_terminal_frame('{"v":1,"type":"world.patch","ops":[]}'),
		"small terminal grid and row packets offload to the worker queue while control patches stay inline")
	var png := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8).save_png_to_buffer()
	link.image_paste(0x12345678, png)
	var binary := PackedByteArray()
	for i in 500:
		link.poll()
		peer.poll()
		while peer.get_available_packet_count():
			var packet := peer.get_packet()
			if not peer.was_string_packet():
				binary = packet
		if not binary.is_empty():
			break
		OS.delay_msec(1)
	check(binary == "01000000785634120000000004000000".hex_decode() + png, "clipboard PNG uses format 4 and zero sequence")
	link.stop()
	peer.close()


func test_rebuild_after_gap() -> void:
	var link := Link.new()
	link.receive(frames[1])
	check(link.state == Link.State.READY, "welcome")
	link.receive(frames[3])
	var gap: Dictionary = frames[4].duplicate(true)
	gap.baseRev = 3
	check(link.receive(gap) == {"v": 1, "type": "world.resync"}, "request snapshot on gap")
	check(link.mirror.rev == 4 and link.mirror.machines.has("local"), "gap leaves model intact")
	link.receive(frames[3])
	link.receive(frames[4])
	check(link.mirror.rev == 5 and link.mirror.machines.keys() == ["sky"], "apply remove and put")
	link.receive(frames[3])
	check(link.mirror.rev == 4 and not link.mirror.machines.has("sky"), "restart replaces mirror")
	var voices: Dictionary = frames.filter(func(frame: Dictionary) -> bool: return frame.type == "voices.status")[0]
	link.receive(voices)
	check(str(link.voices.state) == "installing", "keep the last voices status")
	link.receive(frames[2])
	check(link.voices.is_empty(), "no status without a companion")
	check(link.state == Link.State.INCOMPATIBLE and link.status() == "Update Ovis World", "version refusal")


func test_a_stalled_frame_is_not_a_silent_peer() -> void:
	var server := TCPServer.new()
	check(server.listen(0, "127.0.0.1") == OK, "listen on loopback")
	var link := Link.new()
	link.connect_local(server.get_local_port(), "test")
	# One long frame, as while shaders first compile.
	link._last_seen -= 9000
	link._polled -= 9000
	link.poll()
	check(link.state == Link.State.CONNECTING, "still connecting")
	# Quiet across ordinary frames.
	link._last_seen -= 9000
	link.poll()
	check(link.state == Link.State.RECONNECTING, "gone")
	link.stop()
	server.stop()
