extends "res://tests/case.gd"

const MARKDOWN := "res://core/files/markdown_renderer.gd"


func _renderer() -> GDScript:
	return load(MARKDOWN)


## Blocks written short: a span is [text, style] or [text, style, url].
func _parse(source: String) -> Array:
	return _renderer().call("decode", source.to_utf8_buffer()).content


func _p(text: String) -> Dictionary:
	return {"type":"paragraph", "spans":[[text, 0]]}


func _code(text: String) -> Dictionary:
	return {"type":"code", "text":text}


func _item(marker: String, blocks: Array) -> Dictionary:
	return {"type":"item", "marker":marker, "blocks":blocks}


func test_it_takes_text_files_named_as_markdown() -> void:
	for file_name: String in ["a.md", "A.MD", "b.markdown", "c.mdx"]:
		var takes: bool = _renderer().call("takes", {"kind":"text", "name":file_name})
		check(takes, "takes " + file_name)
	for info: Dictionary in [{"kind":"text", "name":"a.txt"}, {"kind":"text", "name":"md"}, {"kind":"binary", "name":"a.md"}]:
		var takes: bool = _renderer().call("takes", info)
		check(not takes, "leaves %s" % info)


func test_small_inputs_give_these_blocks() -> void:
	const BOLD := 1
	const ITALIC := 2
	const STRIKE := 4
	const CODE := 8
	const IMAGE := 16
	for case: Array in [
		["# One\n### Three ###\n#hash", [{"type":"heading", "level":1, "spans":[["One", 0]]},
			{"type":"heading", "level":3, "spans":[["Three", 0]]}, _p("#hash")]],
		["one\ntwo\n\nthree  \nfour\\\nfive", [_p("one two"), _p("three\nfour\nfive")]],
		["a **b** *c* __d__ _e_ ~~f~~ `g*h` ***i***", [{"type":"paragraph", "spans":[["a ", 0], ["b", BOLD], [" ", 0], ["c", ITALIC],
			[" ", 0], ["d", BOLD], [" ", 0], ["e", ITALIC], [" ", 0], ["f", STRIKE], [" ", 0], ["g*h", CODE], [" ", 0], ["i", BOLD | ITALIC]]}]],
		["**a *b***", [{"type":"paragraph", "spans":[["a ", BOLD], ["b", BOLD | ITALIC]]}]],
		["2 * 3 * 4, snake_case_name, **open, `tick, \\*not\\*", [_p("2 * 3 * 4, snake_case_name, **open, `tick, *not*")]],
		["```sh\n# no heading\n**x**\n```\nafter", [_code("# no heading\n**x**"), _p("after")]],
		["~~~~\n```\n~~~~\n\n    indented\n\n\tmore\n\nafter", [_code("```"), _code("indented\n\nmore"), _p("after")]],
		["```\nnever closed\n\ntail", [_code("never closed\n\ntail")]],
		["- a\n- b\n  - c\n\n    more\n* [ ] d\n+ [x] e", [_item("•", [_p("a")]),
			_item("•", [_p("b"), _item("•", [_p("c"), _p("more")])]), _item("☐", [_p("d")]), _item("☒", [_p("e")])]],
		["3. c\n3. d\n   - e\n1) f", [_item("3.", [_p("c")]), _item("4.", [_p("d"), _item("•", [_p("e")])]), _item("1)", [_p("f")])]],
		["1. run\n\n   ```\n   ls\n   ```\nlazy", [_item("1.", [_p("run"), _code("ls")]), _p("lazy")]],
		["- wraps\nonto here", [_item("•", [_p("wraps onto here")])]],
		["In 1999\n2000. was fine", [_p("In 1999 2000. was fine")]],
		["> said\n> - so\n\n> > nested", [{"type":"quote", "blocks":[_p("said"), _item("•", [_p("so")])]},
			{"type":"quote", "blocks":[{"type":"quote", "blocks":[_p("nested")]}]}]],
		["| a | **b** |\n|---|:-:|\n| 1 \\| 2 |\n| 3 | 4 | extra |\n\ntail", [{"type":"table", "rows":[
			[[["a", 0]], [["b", BOLD]], []], [[["1 | 2", 0]], [], []], [[["3", 0]], [["4", 0]], [["extra", 0]]]]}, _p("tail")]],
		["a | b\nno table", [_p("a | b no table")]],
		["a\n\n---\n* * *\n___", [_p("a"), {"type":"rule"}, {"type":"rule"}, {"type":"rule"}]],
		["---\ntitle: x\n# not a heading\n---\nbody", [_code("title: x\n# not a heading"), _p("body")]],
		["<div align=\"center\">\n  <b>**x**</b>\n</div>\n\nmore", [{"type":"raw", "text":"<div align=\"center\">\n  <b>**x**</b>\n</div>"}, _p("more")]],
		["[in](https://a.b/c_d \"t\") <https://e.f> see https://g.h/i_(j). [ref][1]", [{"type":"paragraph", "spans":[["in", 0, "https://a.b/c_d"], [" ", 0],
			["https://e.f", 0, "https://e.f"], [" see ", 0], ["https://g.h/i_(j)", 0, "https://g.h/i_(j)"], [". [ref][1]", 0]]}]],
		["![a cat](img/c.png) [![badge](b.svg)](https://ci)", [{"type":"paragraph", "spans":[["Image: a cat (img/c.png)", IMAGE], [" ", 0],
			["Image: badge (b.svg)", IMAGE, "https://ci"]]}]],
	]:
		var blocks := _parse(str(case[0]))
		var same: bool = blocks == case[1]
		check(same, "%s gives %s" % [str(case[0]).c_escape(), blocks])


func test_no_text_is_lost_and_hostile_input_is_quick() -> void:
	var words := ["Setext", "===", "[^1]:", "foot", "[id]:", "<!--", "hidden", "-->", "deep"]
	var shown := str(_parse("Setext\n===\n\n[^1]: foot\n\n[id]: x\n\n<!-- hidden -->\n\n" + "> ".repeat(40) + "deep"))
	for word: String in words:
		check(shown.contains(word), "keeps " + word)
	var started := Time.get_ticks_msec()
	for source: String in ["*a ".repeat(3000), "_a ".repeat(3000), "[".repeat(9000), "[a](".repeat(2000), "`a ``b ".repeat(1200),
			"**".repeat(4000), "- ".repeat(4000), "> ".repeat(4000), "  - x\n".repeat(3000), "\n".repeat(9000) + "x",
			"a <!--".repeat(3000), "a <a b=\"".repeat(3000)]:
		var blocks := _parse(source)
		var parsed: bool = source.strip_edges() == "" or not blocks.is_empty()
		check(parsed, "parses " + source.left(12))
	check(Time.get_ticks_msec() - started < 5000, "in %d ms" % (Time.get_ticks_msec() - started))


func test_a_table_too_wide_or_too_big_shows_as_its_raw_text() -> void:
	var wide := "|%s\n|%s" % ["h|".repeat(40), "---|".repeat(40)]
	var ragged := "|a|b|\n|---|---|\n|%s\n%s" % ["x|".repeat(1000), "|a|b|\n".repeat(200)]
	for source: String in [wide, ragged.strip_edges()]:
		var blocks := _parse(source)
		var same: bool = blocks == [{"type":"raw", "text":source}]
		check(same, "raw: " + source.left(20).c_escape())
	# The limit is for the whole file: each of these tables is small enough alone.
	var table := "|a|b|c|d|\n|---|---|---|---|\n" + "|1|2|3|4|\n".repeat(500)
	var cells := 0
	var types: Array[String] = []
	for block: Dictionary in _parse((table + "\n").repeat(10)):
		types.append(str(block.type))
		if block.type == "table":
			var rows: Array = block.rows
			var header: Array = rows[0]
			cells += rows.size() * header.size()
	check(types.size() == 10 and types[0] == "table" and types[9] == "raw" and cells <= 10_000, "%d cells: %s" % [cells, types])


func test_an_inline_html_tag_stays_as_written() -> void:
	const BOLD := 1
	for source: String in ["Use <img alt=\"**optional**\" src=\"https://example.org/logo.png\"> here.",
			"a <!-- **x** https://c.d --> b <span data-x='[y](https://e.f)'/> `z"]:
		var blocks := _parse(source)
		var same: bool = blocks == [_p(source)]
		check(same, "%s gives %s" % [source, blocks])
	var bold := _parse("**a <b title=\"**\">c</b>**")
	var whole: bool = bold == [{"type":"paragraph", "spans":[["a <b title=\"**\">c</b>", BOLD]]}]
	check(whole, "emphasis doesn't close inside a tag: %s" % [bold])


func test_the_formatted_view_shows_less_of_a_large_file_than_the_text_view() -> void:
	var result: Dictionary = _renderer().call("decode", ("a".repeat(99) + "\n").repeat(6000).to_utf8_buffer())
	check(str(result.get("note")) == "Showing the first 512 KiB", "says it was cut: %s" % result.get("note"))


func _shown(source: String) -> Control:
	var view: Control = _renderer().new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.size = Vector2(900, 700)
	view.call("present", _parse(source), "a.md", 0)
	return view


func _page(view: Control) -> RichTextLabel:
	return view.find_children("*", "RichTextLabel", true, false)[0]


func test_markup_in_a_file_shows_as_it_is_written() -> void:
	var source := "[b]bold[/b] [img]res://icon.svg[/img] [url=https://x.y]go[/url] [color=red]r[/color]"
	var view := _shown("%s\n\n```\n%s\n```\n\n# %s\n\n| %s |\n|---|" % [source, source, source, source])
	var page := _page(view)
	check(not page.bbcode_enabled and page.get_parsed_text().count(source) == 4, "literal everywhere: %s" % page.get_parsed_text())
	view.free()


func test_a_copied_table_keeps_its_cells_and_rows_apart() -> void:
	var view := _shown("| name | value |\n|---|---|\n| a | 1 |")
	var copied: Array[String] = []
	view.set("clipboard_set", func(text: String) -> void: copied.append(text))
	_page(view).select_all()
	var copy := InputEventKey.new()
	copy.keycode = KEY_C
	copy.ctrl_pressed = true
	copy.pressed = true
	view.call("key_input", copy)
	check(copied.size() == 1 and copied[0].strip_edges() == "name\tvalue\na\t1", "copies %s" % [copied])
	view.free()


func test_only_web_links_open_and_nothing_else_is_loaded() -> void:
	var view := _shown("[web](https://a.b) [file](../c.md) [js](javascript:alert) ![pic](https://t.r/a.png)")
	var opened: Array[String] = []
	view.set("open_url", func(url: String) -> void: opened.append(url))
	var page := _page(view)
	var text := page.get_parsed_text()
	for part: String in ["web", "file (../c.md)", "js (javascript:alert)", "Image: pic (https://t.r/a.png)"]:
		check(text.contains(part), "shows %s: %s" % [part, text])
	check(not text.contains("https://a.b"), "a web link shows its words")
	for target: Variant in ["https://a.b", "HTTP://c.d/e", "../c.md", "file:///etc/passwd", "javascript:alert", "https://", "https://a b", 7]:
		page.meta_clicked.emit(target)
	check(opened == ["https://a.b", "HTTP://c.d/e"], "opens %s" % [opened])
	view.free()


func test_the_column_and_headings_follow_the_text_size() -> void:
	var view := _shown("# Title\n\nbody")
	view.size = Vector2(1600, 700)
	var page := _page(view)
	var box := page.get_theme_stylebox("normal")
	var column := 1600 - box.content_margin_left - box.content_margin_right
	check(is_equal_approx(box.content_margin_left, box.content_margin_right) and column > 600 and column < 900, "a readable column: %d" % column)
	var theme := Theme.new()
	theme.default_font_size = 32
	view.theme = theme
	check(page.get_theme_font_size("normal_font_size") == 32 and page.get_parsed_text().contains("Title"), "shows again at a new size")
	check(1600 - box.content_margin_left - box.content_margin_right > column * 1.5, "with a wider column")
	view.free()
