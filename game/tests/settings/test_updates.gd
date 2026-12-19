extends "res://tests/case.gd"

const Updates = preload("res://core/settings/updates.gd")
const GraphicsCard = preload("res://core/settings/graphics_card.gd")
const ReleasePlatform = preload("res://platform/release_platform.gd")


func test_semver_parsing_and_comparison() -> void:
	check(Updates.parse_semver("0.1.0") == PackedInt32Array([0, 1, 0]), "plain semver")
	check(Updates.parse_semver("v1.2.3") == PackedInt32Array([1, 2, 3]), "v-prefixed semver")
	check(Updates.parse_semver("  V0.10.2  ") == PackedInt32Array([0, 10, 2]), "trimmed uppercase V")
	for bad: String in ["", "0.1", "0.1.0.1", "v0.2.0-rc1", "v-1.0.0", "v+1.0.0", "abc", "1.2.x"]:
		check(Updates.parse_semver(bad).is_empty(), "reject invalid version: " + bad)
	check(Updates.is_newer("v0.2.0", "0.1.0"), "minor bump is newer")
	check(Updates.is_newer("v0.10.0", "0.2.0"), "multi-digit minor compares numerically")
	check(Updates.is_newer("v1.0.0", "0.9.9"), "major bump is newer")
	check(Updates.is_newer("v0.1.1", "0.1.0"), "patch bump is newer")
	check(not Updates.is_newer("v0.1.0", "0.1.0"), "equal version is not newer")
	check(not Updates.is_newer("v0.0.9", "0.1.0"), "older version is not newer")
	check(not Updates.is_newer("v0.2.0-beta.1", "0.1.0"), "prerelease is not newer")


func test_release_url_validation() -> void:
	var good := "https://github.com/ricardofelixb/ovis-world/releases/tag/v0.2.0"
	check(Updates.release_url(good, "v0.2.0") == good, "accept official GitHub release tag URL")
	check(
		Updates.release_url("https://evil.example/releases/tag/v0.2.0", "v0.2.0") == good,
		"reject foreign host and build official tag URL",
	)
	check(
		Updates.release_url("file:///etc/passwd", "v0.2.0") == good,
		"reject file scheme and fall back to tag URL",
	)
	check(
		Updates.release_url("https://github.com/ricardofelixb/ovis-world/releases/tag/v0.2.0 bad", "v0.2.0") == good,
		"reject whitespace in URL",
	)
	check(
		Updates.release_url("https://github.com/ricardofelixb/ovis-world/releases/../evil", "v0.2.0") == good,
		"reject path traversal in URL",
	)
	check(
		Updates.release_url("https://evil.example/bad", "not-a-tag") == Updates.RELEASES_URL,
		"fall back to repo releases page when tag is invalid",
	)


func test_parse_latest_response() -> void:
	var linux_suffix := ReleasePlatform.asset_suffix("Linux")
	var mac_suffix := ReleasePlatform.asset_suffix("macOS")
	var win_suffix := ReleasePlatform.asset_suffix("Windows")
	check(linux_suffix == "-linux-x86_64.tar.gz", "linux asset suffix")
	check(mac_suffix == "-macos-arm64.zip", "macOS asset suffix")
	check(win_suffix == "-windows-x86_64.zip", "windows asset suffix")

	var newer_body := JSON.stringify({
		"tag_name": "v0.2.0",
		"html_url": "https://github.com/ricardofelixb/ovis-world/releases/tag/v0.2.0",
		"draft": false,
		"prerelease": false,
		"assets": [
			{"name": "ovis-world-v0.2.0-linux-x86_64.tar.gz", "state": "uploaded"},
			{"name": "ovis-world-v0.2.0-macos-arm64.zip", "state": "uploaded"},
			{"name": "ovis-world-v0.2.0-windows-x86_64.zip", "state": "uploaded"},
		],
	}).to_utf8_buffer()
	var avail := Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, newer_body, "0.1.0", linux_suffix)
	check(avail["status"] == "available", "newer release with matching asset reported available")
	check(avail["version"] == "0.2.0", "normalized version returned")
	check(avail["url"] == "https://github.com/ricardofelixb/ovis-world/releases/tag/v0.2.0", "release URL returned")
	check(Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, newer_body, "0.1.0", mac_suffix)["status"] == "available", "macOS asset recognized")
	check(Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, newer_body, "0.1.0", win_suffix)["status"] == "available", "Windows asset recognized")

	var empty_assets_body := JSON.stringify({
		"tag_name": "v0.2.0",
		"html_url": "https://github.com/ricardofelixb/ovis-world/releases/tag/v0.2.0",
		"assets": [],
	}).to_utf8_buffer()
	check(
		Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, empty_assets_body, "0.1.0", linux_suffix)["status"] == "current",
		"newer release without uploaded assets is not advertised yet",
	)

	var other_os_body := JSON.stringify({
		"tag_name": "v0.2.0",
		"html_url": "https://github.com/ricardofelixb/ovis-world/releases/tag/v0.2.0",
		"assets": [{"name": "ovis-world-v0.2.0-windows-x86_64.zip", "state": "uploaded"}],
	}).to_utf8_buffer()
	check(
		Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, other_os_body, "0.1.0", linux_suffix)["status"] == "current",
		"newer release missing current platform asset is not advertised",
	)

	var starter_body := JSON.stringify({
		"tag_name": "v0.2.0",
		"html_url": "https://github.com/ricardofelixb/ovis-world/releases/tag/v0.2.0",
		"assets": [{"name": "ovis-world-v0.2.0-linux-x86_64.tar.gz", "state": "starter"}],
	}).to_utf8_buffer()
	check(
		Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, starter_body, "0.1.0", linux_suffix)["status"] == "current",
		"incomplete starter upload is not advertised",
	)

	var current_body := JSON.stringify({
		"tag_name": "v0.1.0",
		"html_url": "https://github.com/ricardofelixb/ovis-world/releases/tag/v0.1.0",
	}).to_utf8_buffer()
	var current := Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, current_body, "0.1.0")
	check(current["status"] == "current", "matching release reported up to date")

	var draft_body := JSON.stringify({
		"tag_name": "v0.2.0",
		"draft": true,
	}).to_utf8_buffer()
	check(Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, draft_body, "0.1.0")["status"] == "error", "draft rejected")

	var pre_body := JSON.stringify({
		"tag_name": "v0.2.0",
		"prerelease": true,
	}).to_utf8_buffer()
	check(Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, pre_body, "0.1.0")["status"] == "error", "prerelease rejected")

	check(Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 403, newer_body, "0.1.0")["status"] == "error", "non-200 HTTP rejected")
	check(Updates.parse_latest_response(HTTPRequest.RESULT_TIMEOUT, 0, PackedByteArray(), "0.1.0")["status"] == "error", "transport error rejected")
	check(Updates.parse_latest_response(HTTPRequest.RESULT_SUCCESS, 200, "not-json".to_utf8_buffer(), "0.1.0")["status"] == "error", "bad JSON rejected")


func test_settings_card_update_flow() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var view := SubViewport.new()
	view.size = Vector2i(1280, 720)
	root.add_child(view)
	var card := GraphicsCard.new()
	var opened: Array[String] = []
	var pending: Array[Callable] = []
	card.open_url = func(url: String) -> Error:
		opened.append(url)
		return OK
	card.request_latest = func(done: Callable) -> void:
		pending.append(done)
	view.add_child(card)
	check(pending.is_empty(), "opening settings does not make unsolicited network calls")
	check(card._update_version.visible and card._update_version.text == "Version " + Updates.VERSION, "shows current version initially")
	check(not card._update_status.visible, "status line hidden before checking")
	check(not card._update_open.visible, "release page button hidden before an update is found")

	card._update_check.pressed.emit()
	check(pending.size() == 1, "clicking Check for updates starts one request")
	check(card._update_check.disabled, "button disables while checking")
	check(card._update_version.visible and card._update_version.text == "Version " + Updates.VERSION, "version stays visible while checking")
	card._update_check.pressed.emit()
	check(pending.size() == 1, "duplicate clicks ignored while in flight")

	var newer_body := JSON.stringify({
		"tag_name": "v9.9.9",
		"html_url": "https://github.com/ricardofelixb/ovis-world/releases/tag/v9.9.9",
		"assets": [
			{"name": "ovis-world-v9.9.9-linux-x86_64.tar.gz", "state": "uploaded"},
			{"name": "ovis-world-v9.9.9-macos-arm64.zip", "state": "uploaded"},
			{"name": "ovis-world-v9.9.9-windows-x86_64.zip", "state": "uploaded"},
		],
	}).to_utf8_buffer()
	var done: Callable = pending.pop_back()
	done.call(HTTPRequest.RESULT_SUCCESS, 200, newer_body)
	check(not card._update_check.disabled, "button re-enables after response")
	check(card._update_version.visible and card._update_version.text == "Version " + Updates.VERSION, "installed version stays visible when update available")
	check(card._update_status.visible and "v9.9.9" in card._update_status.text, "status shows available version")
	check(card._update_open.visible, "release page button shown when update available")
	card._update_open.pressed.emit()
	check(opened == ["https://github.com/ricardofelixb/ovis-world/releases/tag/v9.9.9"], "opens validated release URL")

	card._update_check.pressed.emit()
	var same_body := JSON.stringify({"tag_name": "v" + Updates.VERSION}).to_utf8_buffer()
	done = pending.pop_back()
	done.call(HTTPRequest.RESULT_SUCCESS, 200, same_body)
	check(card._update_version.visible and card._update_version.text == "Version " + Updates.VERSION, "installed version stays visible when up to date")
	check(card._update_status.visible and "Up to date" in card._update_status.text, "status shows up to date")
	check(not card._update_open.visible, "release page button hidden when up to date")

	card._update_check.pressed.emit()
	done = pending.pop_back()
	done.call(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedByteArray())
	check(card._update_version.visible and card._update_version.text == "Version " + Updates.VERSION, "installed version stays visible on error")
	check(card._update_status.visible and "Could not check" in card._update_status.text, "status shows calm error on failure")
	check(not card._update_check.disabled, "button re-enables for retry after error")
	card.hide()
	card.show()
	check(card._update_version.visible and card._update_version.text == "Version " + Updates.VERSION, "installed version still visible after reopening settings")
	view.free()
