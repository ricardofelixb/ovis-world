extends "res://tests/case.gd"

const TEXT := "res://core/files/text_renderer.gd"


class Log extends Logger:
	var seen: Array[String] = []
	func _log_message(message: String, _error: bool) -> void:
		seen.append(message)
	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor: bool, _type: int,
			_trace: Array[ScriptBacktrace]) -> void:
		seen.append(code + rationale)


func _decode(bytes: PackedByteArray) -> Dictionary:
	return (load(TEXT) as GDScript).call("decode", bytes)


func _text(source: String) -> Dictionary:
	return _decode(source.to_utf8_buffer())


func test_it_takes_what_ovis_calls_text() -> void:
	var renderer := load(TEXT) as GDScript
	for mime: String in ["text/plain", "text/x-python", "application/json", "text/markdown"]:
		var takes: bool = renderer.call("takes", {"kind":"text", "mime":mime})
		check(takes, "takes " + mime)
	for kind: String in ["binary", "image", "pdf"]:
		var takes: bool = renderer.call("takes", {"kind":kind, "mime":"text/plain"})
		check(not takes, "leaves " + kind)


func test_lines_end_where_an_editor_ends_them() -> void:
	check(_text("one\r\ntwo\n\nfour\n") == {"content":"one\ntwo\n\nfour"}, "no carriage returns or phantom last line")
	check(_text("") == {"content":""}, "an empty file shows as empty")


func test_only_the_start_of_a_large_file_is_shown() -> void:
	var wide := ("é".repeat(499) + "\n").repeat(3000)
	var cut := _text("a" + wide)
	check(str(cut.get("note")) == "Showing the first 1 MiB", "says it was cut: %s" % cut.get("note"))
	var shown: String = cut.content
	var size := shown.to_utf8_buffer().size()
	check(size <= 1048576 and size > 1048000, "keeps 1 MiB: %d" % size)
	check(("a" + wide).begins_with(shown) and not shown.contains("�"), "never half a character")

	var many := _text("x\n".repeat(30000))
	check(str(many.content).count("\n") == 19999 and str(many.get("note")) == "Showing the first 20,000 lines", "keeps 20,000 lines: %s" % many.get("note"))
	check(not _text("x\n".repeat(20000)).has("note"), "exactly 20,000 lines are all there")

	var long := _text("a".repeat(10001) + "\nshort")
	check(str(long.content) == "a".repeat(10000) + "\nshort" and str(long.get("note")) == "Lines are cut at 10,000 characters", "cuts a long line: %s" % long.get("note"))
	check(not _text("a".repeat(10000) + "\r\n").has("note"), "exactly 10,000 characters are all there")
	check(str(_text(("b".repeat(20000) + "\n").repeat(100)).get("note")) == "Showing the first 1 MiB   ·   Lines are cut at 10,000 characters",
		"names every cut")


func test_a_nul_byte_is_not_text() -> void:
	var late := "a\n".repeat(700000).to_utf8_buffer()
	late.append(0)
	for bytes: PackedByteArray in [PackedByteArray([0x50, 0x4b, 3, 4, 0, 0]), late]:
		check(_decode(bytes) == {"error":"unsupported"}, "refused")


func test_invalid_utf8_shows_with_replacements_and_no_engine_errors() -> void:
	var log := Log.new()
	OS.add_logger(log)
	for case: Array in [
		[[0x61, 0xff, 0x62], "a�b"],
		[[0xc3, 0x0a, 0x62], "�\nb"], # A cut sequence keeps what follows it.
		[[0xed, 0xa0, 0x80], "���"], # A surrogate.
		[[0xc0, 0xaf], "��"], # Overlong.
		[[0xe0, 0x80, 0xaf], "���"],
		[[0xf4, 0x90, 0x80, 0x80], "����"], # Past the last code point.
		[[0x61, 0xe2, 0x82], "a��"], # The file ends mid-character.
		[[0xef, 0xbb, 0xbf, 0xc3, 0xa9, 0xe2, 0x82, 0xac, 0xf0, 0x9f, 0x90, 0x91], "é€🐑"],
	]:
		var raw: Array = case[0]
		var bytes := PackedByteArray(raw)
		check(_decode(bytes) == {"content":case[1]}, "%s decodes to %s" % [bytes.hex_encode(), _decode(bytes)])
	OS.remove_logger(log)
	check(log.seen.is_empty(), "nothing logged: %s" % [log.seen])
