extends "speech/voice_actions.gd"
## Scope device changes to the live XR office. Never infer mic consent from
## the runtime having permission, or from an externally routed Default node.

class Devices:
	# PipeWire selects the input by serial. Never change Godot's input
	# device: PulseAudio can reopen a Record stream on the wrong source.
	var _source := "Default"

	func capture_launcher() -> Callable:
		return OS.execute_with_pipe

	func available(input: bool) -> PackedStringArray:
		return AudioServer.get_input_device_list() if input else AudioServer.get_output_device_list()

	func current(input: bool) -> String:
		return _source if input else AudioServer.output_device

	func select(input: bool, device: String) -> void:
		if input:
			_source = device
		else:
			AudioServer.output_device = device


class Route:
	var input: bool
	var selected := ""
	var previous := ""
	var switch_deadline := 0

	func _init(microphone: bool) -> void:
		input = microphone

	func restore(devices: Devices) -> void:
		if previous and (switch_deadline or devices.current(input) != previous):
			devices.select(input, previous)
		switch_deadline = 0
		previous = ""
		selected = ""

	func matches(devices: Devices, check_list := false) -> bool:
		return not selected.is_empty() and selected == devices.current(input) \
			and (not check_list or selected in devices.available(input))

	func switching(devices: Devices) -> bool:
		if not switch_deadline:
			return false
		if matches(devices):
			switch_deadline = 0
			return false
		return Time.get_ticks_msec() < switch_deadline

	func connect_headset(devices: Devices) -> bool:
		if switching(devices):
			return false
		if matches(devices, true):
			return true
		restore(devices)
		var options := devices.available(input)
		var names := ["wivrn.source", "WiVRn(microphone)"] if input else ["wivrn.sink", "WiVRn"]
		for device: String in names:
			if device not in options:
				continue
			previous = devices.current(input)
			selected = device
			if previous != device:
				devices.select(input, device)
			if matches(devices):
				return true
			# PulseAudio applies the requested sink on the mixer thread.
			# Keep the original name, but don't authorize a pending route.
			if not input:
				switch_deadline = Time.get_ticks_msec() + 1000
				return false
			restore(devices)
		return false


var devices: Devices
var microphone := Route.new(true)
var speakers := Route.new(false)
var permitted: bool:
	get: return not microphone.selected.is_empty()
var _check_at := 0


func input_device() -> String:
	return microphone.selected if microphone.matches(devices) else ""


func output_device() -> String:
	return speakers.selected if speakers.matches(devices) else ""


func sample(frame: Frame) -> void:
	# Check the selected names every sample. Enumerate only at action edges
	# and on a slow hot-unplug poll while using the route.
	var starting := not can_cancel and ((frame.talk and not _talk) or (frame.replay and not _replay))
	if starting and not speakers.selected:
		speakers.connect_headset(devices)
	if speakers.switching(devices):
		cancel("Waiting for WiVRn audio · retry when ready")
		return
	var check := starting or (can_send and frame.trigger and not _trigger) or now_ms() >= _check_at
	if check:
		_check_at = now_ms() + 1000
	if (permitted and not microphone.matches(devices, check)) or (speakers.selected and not speakers.matches(devices, check)):
		restore()
		status = "WiVRn audio changed · check Y"
		return
	frame.mic_permitted = permitted
	update(frame)
	if permitted and (not microphone.matches(devices) or not speakers.matches(devices)):
		restore()
		status = "WiVRn audio changed · check Y"


func toggle_mic() -> void:
	cancel()
	if permitted:
		microphone.restore(devices)
		status = "Microphone off"
	elif speakers.connect_headset(devices) and microphone.connect_headset(devices):
		status = "Headset mic allowed · hold A to talk"
	else:
		status = "WiVRn audio unavailable · check devices"


func close() -> void:
	restore()
	# The Session outlives an XR-to-desktop handoff. Reap both children now.
	if _pipewire:
		_pipewire.shutdown()


func restore() -> void:
	cancel()
	microphone.restore(devices)
	speakers.restore(devices)
