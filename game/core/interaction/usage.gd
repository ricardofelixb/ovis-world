extends Node

## The subscription limits the companion last reported. Kept in memory only.

signal changed

const Link = preload("res://core/link/link.gd")
const FRESH_SECONDS := 60.0
# The companion gives up after 20 s, so a later reply was lost.
const REPLY_SECONDS := 25.0

static var _serial := 0
var plans: Array[Dictionary] = []
## False while the numbers predate a lost link or a failed read.
var current := false
var failed := false
var waiting: bool:
	get: return not _request.is_empty()
## The first read is still out.
var pending: bool:
	get: return waiting and not failed and _received_at == 0
var _link: Link
var _live := false
var _request := ""
# Wall time also counts while the PC sleeps.
var _received_at := 0.0
var _reply := Timer.new()


func _init() -> void:
	_reply.one_shot = true
	_reply.timeout.connect(_fail)
	add_child(_reply)


func setup(link: Link) -> void:
	_link = link
	_link.state_changed.connect(_sync)
	_link.received.connect(_receive)
	_sync()


func _exit_tree() -> void:
	if _link:
		if _link.state_changed.is_connected(_sync):
			_link.state_changed.disconnect(_sync)
		if _link.received.is_connected(_receive):
			_link.received.disconnect(_receive)


func elapsed_ms() -> int:
	return maxi(0, int((Time.get_unix_time_from_system() - _received_at) * 1000))


func refresh() -> void:
	if _live and not waiting and not (current and elapsed_ms() < FRESH_SECONDS * 1000):
		_read()


func _read() -> void:
	_serial += 1
	_request = "usage-%d" % _serial
	_reply.start(REPLY_SECONDS)
	_link.send({"v":1, "type":"usage.read", "id":_request})


func _sync() -> void:
	var live := _link.state == Link.State.READY and _link.host_state == "connected"
	if live == _live:
		return
	_live = live
	current = false
	failed = not live
	_request = ""
	_reply.stop()
	if live:
		_read()
	changed.emit()


func _receive(frame: Dictionary) -> void:
	if frame.get("type") == "link.state":
		_sync()
	elif frame.get("type") == "usage.report" and waiting and frame.get("id") == _request:
		if frame.has("error"):
			_fail()
			return
		_request = ""
		_reply.stop()
		var reported: Array = frame.plans
		plans.assign(reported)
		_received_at = Time.get_unix_time_from_system()
		current = true
		failed = false
		changed.emit()


func _fail() -> void:
	_request = ""
	_reply.stop()
	current = false
	failed = true
	changed.emit()
