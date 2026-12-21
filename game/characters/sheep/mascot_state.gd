class_name MascotState
extends Resource

## One resource per desk. Positions are world metres; row zero is the top of the terminal.
@export var state: StringName = &"unknown"
@export var intensity := 0.0
@export var user_distance := INF
@export var user_position := Vector3.ZERO
@export var speaking_envelope := 0.0
@export var cursor_row := 0
@export var listening := false
@export var nodding := false
@export var preparing := false
