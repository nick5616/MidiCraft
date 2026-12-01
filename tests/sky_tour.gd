extends Node
## A guided flight through the Sky for recordings (best on headphones: each
## instrument sounds from where its stars are). Every view, the legend, line
## layers and color schemes, flying up to an instrument to hear it close, and
## the song drawing itself. Never idle: the song plays throughout and the
## camera is always moving.
##
##   godot --path . --write-movie sky.avi --fixed-fps 30 -- --sky-tour

var sky: Node
var t := 0.0
var _log := PackedStringArray()


func _process(delta: float) -> void:
	t += delta
	if t > 170.0:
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


## Turns the view like a hand on the mouse (radians per second).
func pan(yaw_rate: float, secs: float, pitch_rate := 0.0) -> void:
	var end := t + secs
	while t < end:
		await get_tree().process_frame
		var m := InputEventMouseMotion.new()
		var dt := get_process_delta_time()
		m.relative = Vector2(-yaw_rate * dt, -pitch_rate * dt) / 0.0022
		m.device = Player.BOT_DEVICE
		Input.parse_input_event(m)


## Turns to face a point, eased.
func face(p: Vector3, secs: float) -> void:
	var cam: Camera3D = sky.camera
	var d := p - cam.global_position
	var yaw := atan2(-d.x, -d.z)
	var pit := atan2(d.y, Vector2(d.x, d.z).length())
	var dy: float = wrapf(yaw - sky._yaw, -PI, PI)
	var dp: float = pit - sky._pitch
	await pan(dy / secs, secs, dp / secs)


func fly(dir: Vector3, secs: float) -> void:
	sky._bot_move = dir
	await wait(secs)
	sky._bot_move = Vector3.ZERO


func say(s: String) -> void:
	_log.append("[%6.2f] %s" % [t, s])


func run(s: Node) -> void:
	sky = s
	await get_tree().process_frame
	say("the ensemble, from the middle of the band")
	await wait(2.5)
	await key(KEY_L)
	await pan(0.35, 6.0)
	await key(KEY_L)
	say("turn round the band: each instrument is heard from where it is")
	await pan(-0.5, 7.0)
	say("fly up to an instrument to hear it up close")
	var lane := 0
	var best := 0
	for l in sky.lanes:
		if sky.lane_order[l].size() > best and not sky.drum[sky.lane_order[l][0]]:
			best = sky.lane_order[l].size()
			lane = l
	await face(sky.voice_center[lane], 1.2)
	await fly(Vector3(0, 0, -1), 1.4)
	await wait(3.0)
	await fly(Vector3(0, 0, 1), 1.4)
	say("follow the music")
	await key(KEY_F)
	await wait(5.0)
	say("phrase spiral")
	await key(KEY_2)
	await wait(2.4)
	await key(KEY_F)
	await wait(5.0)
	say("bar helix")
	await key(KEY_3)
	await wait(2.4)
	await key(KEY_F)
	await wait(4.0)
	say("pitch spiral, one color per instrument, same-note lines")
	await key(KEY_4)
	await wait(1.0)
	await key(KEY_B)
	await key(KEY_V)
	await wait(4.5)
	await key(KEY_V)
	await key(KEY_B)
	await key(KEY_B)
	say("night sky, from the center")
	await key(KEY_5)
	await wait(2.4)
	await key(KEY_F)
	await wait(6.0)
	say("timeline")
	await key(KEY_6)
	await wait(2.4)
	await key(KEY_F)
	await wait(4.0)
	say("back among the band, drawing the song as it plays")
	await key(KEY_N)
	await key(KEY_1)
	await wait(2.4)
	await pan(0.4, 6.0)
	print("\n".join(_log))
	print("sky tour done at %.1f s" % t)
	get_tree().quit()
