extends Node

const Link = preload("res://core/link/link.gd")

var link := Link.new()
var pid := -1
var _pipes: Dictionary
var _line := ""
var _attempt := 0
var _deadline := 0


static func executable(platform: String, directory: String) -> String:
	return directory.path_join("ovis-world-companion.exe" if platform == "Windows" else "ovis-world-companion")


static func retry_ms(attempt: int) -> int:
	return mini(30000, 3000 << mini(attempt, 4))


func _ready() -> void:
	_spawn()


func _spawn() -> void:
	link.state = Link.State.STARTING
	var path := executable(OS.get_name(), OS.get_executable_path().get_base_dir())
	var args := PackedStringArray()
	if OS.has_feature("editor"):
		path = "bun"
		args.append("--cwd")
		args.append(ProjectSettings.globalize_path("res://../companion"))
		args.append("src/main.ts")
	_pipes = OS.execute_with_pipe(path, args, false)
	pid = _pipes.get("pid", -1)
	_deadline = Time.get_ticks_msec() + 5000


func _retry(now: int) -> void:
	link.stop()
	_line = ""
	_pipes.clear()
	pid = -1
	link.state = Link.State.RECONNECTING
	_deadline = now + retry_ms(_attempt)
	_attempt += 1


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	match link.state:
		Link.State.STARTING:
			if pid < 0:
				_retry(now)
				return
			# Read first. The line may have waited out a long frame of ours.
			var pipe: FileAccess = _pipes.stdio
			_line += pipe.get_buffer(128).get_string_from_ascii()
			if not _line.contains("\n"):
				if now > _deadline or not OS.is_process_running(pid):
					_retry(now)
				return
			var fields := _line.get_slice("\n", 0).strip_edges().split(" ")
			_line = ""
			if fields.size() != 4 or fields[0] != "OVIS_WORLD_IPC" or fields[3].length() != 64:
				_retry(now)
			elif fields[1] != "1":
				link.state = Link.State.INCOMPATIBLE
			else:
				link.connect_local(fields[2].to_int(), fields[3])
		Link.State.READY, Link.State.CONNECTING:
			link.poll()
			if link.state == Link.State.RECONNECTING:
				_retry(now)
			elif link.state == Link.State.READY and now > _deadline:
				_attempt = 0
		Link.State.RECONNECTING:
			if pid != -1:
				_retry(now)
			elif now >= _deadline:
				_spawn()


func stop() -> void:
	link.stop()
	_pipes.clear()
	pid = -1


func _exit_tree() -> void:
	stop()
