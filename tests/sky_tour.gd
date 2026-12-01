extends Node
## A guided flight through the Sky for recordings: every view, the line layers
## and color schemes, following the music and drawing the song as it plays.
## Never idle: the song plays throughout and the camera is always moving.
##
##   godot --path . --write-movie sky.avi --fixed-fps 30 -- --sky-tour

var sky: Node
var t := 0.0
var _log := PackedStringArray()


func _process(delta: float) -> void:
	t += delta
	if t > 150.0:
		get_tree().quit(1)


func wait(sec: float) -> void:
	var end := t + sec
	while t < end:
		await get_tree().process_frame


func key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = code
		e.keycode = code
		e.pressed = down
		e.device = Player.BOT_DEVICE
		Input.parse_input_event(e)
		await get_tree().process_frame


## Slowly turns the view (a hand on the mouse), for the views you look round.
func pan(dx: float, secs: float) -> void:
	var end := t + secs
	while t < end:
		await get_tree().process_frame
		var m := InputEventMouseMotion.new()
		m.relative = Vector2(dx * get_process_delta_time(), 0)
		m.device = Player.BOT_DEVICE
		Input.parse_input_event(m)


func say(s: String) -> void:
	_log.append("[%6.2f] %s" % [t, s])


func run(s: Node) -> void:
	sky = s
	await get_tree().process_frame
	say("phrase spiral, following the music")
	await wait(3.0)
	await key(KEY_F)
	await wait(7.0)
	say("bar helix")
	await key(KEY_2)
	await wait(2.4)
	await key(KEY_F)
	await wait(6.0)
	say("pitch spiral, colored by pitch, same-note lines")
	await key(KEY_3)
	await wait(1.0)
	await key(KEY_B)
	await key(KEY_V)
	await wait(5.5)
	say("night sky, from the center")
	await key(KEY_4)
	await wait(2.4)
	await key(KEY_F)
	await wait(7.0)
	await key(KEY_F)
	await pan(-260.0, 4.0)
	say("islands of voices")
	await key(KEY_V)
	await key(KEY_B)
	await key(KEY_5)
	await wait(2.4)
	await key(KEY_F)
	await wait(6.0)
	say("timeline")
	await key(KEY_6)
	await wait(2.4)
	await key(KEY_F)
	await wait(5.0)
	say("back to the spiral, drawing itself as it plays")
	await key(KEY_N)
	await key(KEY_1)
	await wait(2.4)
	await pan(-120.0, 4.0)
	await key(KEY_F)
	await wait(6.0)
	print("\n".join(_log))
	print("sky tour done at %.1f s" % t)
	get_tree().quit()
