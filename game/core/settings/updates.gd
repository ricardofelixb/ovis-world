extends RefCounted

const ReleasePlatform = preload("res://platform/release_platform.gd")

const VERSION := "0.1.2" # x-release-please-version
const REPO := "ricardofelixb/ovis-world"
const LATEST_API_URL := "https://api.github.com/repos/ricardofelixb/ovis-world/releases/latest"
const RELEASES_URL := "https://github.com/ricardofelixb/ovis-world/releases"
const ALLOWED_URL_PREFIX := "https://github.com/ricardofelixb/ovis-world/releases/"
const MAX_BODY_BYTES := 262144
const TIMEOUT_SECONDS := 10.0


static func request_headers() -> PackedStringArray:
	return PackedStringArray([
		"Accept: application/vnd.github+json",
		"X-GitHub-Api-Version: 2022-11-28",
		"User-Agent: ovis-world/" + VERSION,
	])


static func parse_semver(raw: String) -> PackedInt32Array:
	var text := raw.strip_edges()
	if text.begins_with("v") or text.begins_with("V"):
		text = text.substr(1)
	var parts := text.split(".")
	if parts.size() != 3:
		return PackedInt32Array()
	var numbers := PackedInt32Array()
	for part: String in parts:
		if part.is_empty() or not _digits_only(part):
			return PackedInt32Array()
		numbers.append(part.to_int())
	return numbers


static func normalize_version(raw: String) -> String:
	var parts := parse_semver(raw)
	if parts.size() != 3:
		return ""
	return "%d.%d.%d" % [parts[0], parts[1], parts[2]]


static func is_newer(candidate: String, current: String = VERSION) -> bool:
	var a := parse_semver(candidate)
	var b := parse_semver(current)
	if a.size() != 3 or b.size() != 3:
		return false
	for i in 3:
		if a[i] != b[i]:
			return a[i] > b[i]
	return false


static func release_url(raw_url: String, tag: String) -> String:
	var candidate := raw_url.strip_edges()
	if candidate.begins_with(ALLOWED_URL_PREFIX) and _is_safe_url(candidate):
		return candidate
	var normalized := normalize_version(tag)
	if not normalized.is_empty():
		return ALLOWED_URL_PREFIX + "tag/v" + normalized
	return RELEASES_URL


static func has_package_asset(assets: Variant, version: String, asset_suffix: String = ReleasePlatform.asset_suffix()) -> bool:
	if not (assets is Array) or version.is_empty():
		return false
	var list: Array = assets
	var prefix := "ovis-world-v" + version
	var expected := prefix + asset_suffix
	for item: Variant in list:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item
		var raw_state: Variant = entry.get("state", "")
		if not (raw_state is String):
			continue
		var asset_state: String = raw_state
		if asset_state != "uploaded":
			continue
		var raw_name: Variant = entry.get("name", "")
		if not (raw_name is String):
			continue
		var asset_name: String = raw_name
		if not asset_suffix.is_empty():
			if asset_name == expected:
				return true
		else:
			for suffix: String in ReleasePlatform.SUFFIXES.values():
				if asset_name == prefix + suffix:
					return true
	return false


static func parse_latest_response(
	result: int,
	response_code: int,
	body: PackedByteArray,
	current: String = VERSION,
	asset_suffix: String = ReleasePlatform.asset_suffix(),
) -> Dictionary[String, String]:
	var error_reply: Dictionary[String, String] = {
		"status": "error",
		"message": "Could not check for updates",
		"version": "",
		"url": RELEASES_URL,
	}
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200 or body.is_empty():
		return error_reply
	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or not (json.data is Dictionary):
		return error_reply
	var data: Dictionary = json.data
	if data.get("draft", false) == true or data.get("prerelease", false) == true:
		return error_reply
	var raw_tag: Variant = data.get("tag_name", "")
	if not (raw_tag is String):
		return error_reply
	var tag: String = raw_tag
	var latest := normalize_version(tag)
	if latest.is_empty():
		return error_reply
	var raw_url: Variant = data.get("html_url", "")
	var url_text: String = raw_url if raw_url is String else ""
	var safe_url := release_url(url_text, tag)
	if is_newer(latest, current) and has_package_asset(data.get("assets", []), latest, asset_suffix):
		return {
			"status": "available",
			"message": "Update available   /   v" + latest,
			"version": latest,
			"url": safe_url,
		}
	var current_norm := normalize_version(current)
	var shown := current_norm if not current_norm.is_empty() else VERSION
	return {
		"status": "current",
		"message": "Up to date",
		"version": shown,
		"url": safe_url,
	}


static func _digits_only(text: String) -> bool:
	for i in text.length():
		var code := text.unicode_at(i)
		if code < 48 or code > 57:
			return false
	return true


static func _is_safe_url(url: String) -> bool:
	if ".." in url:
		return false
	for i in url.length():
		var code := url.unicode_at(i)
		if code <= 32 or code == 127:
			return false
	return true
