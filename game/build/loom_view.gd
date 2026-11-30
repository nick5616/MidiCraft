class_name LoomView
extends Node3D
## Precision on demand: one key turns any Loom into the prototype's 2D grid,
## seen through a snapped orthographic camera. The world keeps playing around
## you; only the active lane is drawn.
##
##   click empty      place a note (drag right to stretch it)
##   drag a note      move it; grab its last cell and drag sideways to resize
##   click a note     hear it          double-click ore   step inside
##   right-drag       mine             shift-drag         select, then C to craft
##   WASD / arrows    pan              wheel              zoom

const DIST := 30.0

var builder: Builder
var camera: Camera3D
var active := false
var zoom := 15.0 # vertical extent in meters
var center := Vector2(16, 12) # local x, y on the Loom

var hover := {}
var _press := {}
var _mining := false
var _selecting := false
var _sel_start := {}
var _panning := false
var _last_click := {"t": -1.0, "id": ""}
var _follow := true
var bot_mouse := Vector2.ZERO # the playtest bot's cursor


## Follow the Tide again (when it's called from somewhere new).
func follow() -> void:
	_follow = true


func setup(b: Builder) -> void:
	builder = b
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child(camera)


## focus: the local x (meters) you were looking at in first person. The view
## opens on it and stays put; without one it follows the Tide.
func enter(focus := -1.0) -> void:
	var loom := builder.loom
	active = true
	_follow = focus < 0.0
	var h := loom.height()
	zoom = clampf(h * 0.65, 5.0, 40.0)
	center = Vector2(minf(loom.length_steps() * Loom.B * 0.5, zoom * 0.9), (loom.home_row() + 0.5) * Loom.B)
	if focus >= 0.0:
		center.x = focus
	_place_camera()
	camera.current = true
	loom.show_grid(builder.lane, true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func exit() -> void:
	active = false
	camera.current = false
	if builder.loom:
		builder.loom.show_grid(builder.lane, false)
		builder.loom.hide_ghost()
	builder.end_drag()


func _place_camera() -> void:
	var loom := builder.loom
	if loom == null:
		return
	var aspect := get_viewport().get_visible_rect().size.aspect()
	var half_w := zoom * 0.5 * aspect
	var L := loom.length_steps() * Loom.B
	center.x = clampf(center.x, half_w - 2.0, maxf(half_w - 2.0, L - half_w + 2.0))
	center.y = clampf(center.y, zoom * 0.5 - 1.0, maxf(zoom * 0.5 - 1.0, loom.height() - zoom * 0.5 + 1.0))
	var z := loom.lane_z(builder.lane)
	camera.global_transform = loom.global_transform * Transform3D(Basis.IDENTITY, Vector3(center.x, center.y, z + DIST))
	camera.size = zoom
	camera.near = DIST - Loom.LANE * 0.5
	camera.far = DIST + 0.6
	loom.show_grid(builder.lane, true)


## Screen position of a local Loom point, for the HUD's labels.
func to_screen(local: Vector3) -> Vector2:
	return camera.unproject_position(builder.loom.to_global(local))


func _mouse_cell(pos: Vector2) -> Dictionary:
	var o := camera.project_ray_origin(pos)
	var n := camera.project_ray_normal(pos)
	return builder.loom.ray_cell(o, n, builder.lane)


func _process(delta: float) -> void:
	if not active or builder.loom == null:
		return
	var loom := builder.loom
	var pan := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		pan.x -= 1
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		pan.x += 1
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		pan.y += 1
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		pan.y -= 1
	if pan != Vector2.ZERO:
		center += pan * zoom * delta
		_follow = false
	# Keep the Tide in view while it plays.
	var ph := loom.playhead()
	if ph >= 0.0 and _follow and _press.is_empty():
		var aspect := get_viewport().get_visible_rect().size.aspect()
		var half_w := zoom * 0.5 * aspect
		var x := ph * Loom.B
		if x < center.x - half_w + 1.0 or x > center.x + half_w - 1.0:
			center.x = x + half_w - 2.0
	_place_camera()

	var mp := bot_mouse if Player.bot else get_viewport().get_mouse_position()
	var c := _mouse_cell(mp)
	hover = c if not c.is_empty() and c["inside"] else {}
	if _selecting and not c.is_empty():
		_update_selection(c)
	elif _mining and not hover.is_empty():
		var it := loom.item_at(hover["x"], loom.y_of(hover["row"]), builder.lane)
		if not it.is_empty():
			builder.mine(it)
	elif not _press.is_empty() and not c.is_empty():
		_drag_to(c)

	if hover.is_empty() or not builder.dragging().is_empty() or _selecting:
		loom.hide_ghost()
	else:
		var it := loom.item_at(hover["x"], loom.y_of(hover["row"]), builder.lane)
		if it.is_empty():
			var held := builder.held()
			var row: int = hover["row"]
			if held["k"] == "m" and not loom.is_drum() and builder.lock:
				row = loom.row_of(Scale.snap(loom.y_of(row), builder.graph.root, builder.graph.mode, Pattern.LO, Pattern.HI))
			loom.show_ghost(hover["x"], row, builder.lane, 1, Color(1, 0.95, 0.8))
		else:
			loom.show_ghost(it["x"], loom.row_of(it["y"]), it["lane"], builder.graph.item_len(it), Color(1, 1, 1))


func _drag_to(c: Dictionary) -> void:
	var loom := builder.loom
	var drag := builder.dragging()
	if drag.is_empty():
		return
	var it := loom.pattern().get_item(drag["id"])
	if it.is_empty():
		return
	if not _press.get("moved", false):
		if c["x"] == _press["c"]["x"] and c["row"] == _press["c"]["row"]:
			return
		_press["moved"] = true
		if drag["mode"] == "grab":
			# Grabbing the last cell of a note and pulling sideways resizes it.
			var horizontal: bool = c["row"] == _press["c"]["row"]
			drag["mode"] = "size" if _press.get("last_cell", false) and horizontal else "move"
	if drag["mode"] == "size":
		var l := clampi(int(c["x"]) - int(it["x"]) + 1, 1, loom.length_steps() - int(it["x"]))
		builder.drag_to({"l": l})
	else:
		var nx := clampi(int(drag["x0"]) + int(c["x"]) - int(_press["c"]["x"]), 0, loom.length_steps() - 1)
		var nrow := clampi(loom.row_of(drag["y0"]) + int(c["row"]) - int(_press["c"]["row"]), 0, loom.rows() - 1)
		var ny := loom.y_of(nrow)
		if it["t"] == "n" and not loom.is_drum() and builder.lock:
			ny = Scale.snap(ny, builder.graph.root, builder.graph.mode, Pattern.LO, Pattern.HI)
		builder.drag_to({"x": nx, "y": ny})


func _unhandled_input(event: InputEvent) -> void:
	if not active or builder.loom == null or not Player.accepts(event):
		return
	var loom := builder.loom
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var c := _mouse_cell(mb.position)
		match mb.button_index:
			MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_follow = false
					if c.is_empty() or not c["inside"]:
						return
					if mb.shift_pressed:
						_selecting = true
						_sel_start = c
						_update_selection(c)
						return
					var it := loom.item_at(c["x"], loom.y_of(c["row"]), builder.lane)
					if it.is_empty():
						var placed := builder.place(c["x"], c["row"], builder.lane)
						if not placed.is_empty():
							builder.begin_drag(placed, "size", true)
							_press = {"c": c, "moved": true, "fresh": true}
					else:
						var now := Loom.now()
						if it["t"] == "p" and _last_click["id"] == it["id"] and now - _last_click["t"] < 0.4:
							_last_click = {"t": -1.0, "id": ""}
							builder.step_inside.emit(it["ref"])
							return
						_last_click = {"t": now, "id": it["id"]}
						builder.begin_drag(it, "grab", false)
						_press = {"c": c, "moved": false, "last_cell": it["t"] == "n" and int(c["x"]) == int(it["x"]) + int(it["l"]) - 1}
				else:
					if _selecting:
						_selecting = false
					elif not _press.is_empty():
						if not _press.get("moved", false):
							var it := loom.pattern().get_item(builder.dragging().get("id", ""))
							if not it.is_empty():
								loom.preview_item(it)
								if it["t"] == "p":
									builder.toast.emit("%s: double-click to step inside" % builder.graph.pattern(it["ref"]).name)
						builder.end_drag()
						_press = {}
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_RIGHT:
				_mining = mb.pressed
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_MIDDLE:
				_panning = mb.pressed
				get_viewport().set_input_as_handled()
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					if mb.ctrl_pressed or mb.alt_pressed:
						builder.cycle_slot(-1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
					else:
						var f := 0.88 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.12
						zoom = clampf(zoom * f, 4.0, 60.0)
				get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _panning:
		var px := zoom / get_viewport().get_visible_rect().size.y
		center += Vector2(-event.relative.x, event.relative.y) * px
		_follow = false
	elif event is InputEventKey and event.pressed and not event.echo and not event.ctrl_pressed:
		var it := {}
		if not hover.is_empty():
			it = loom.item_at(hover["x"], loom.y_of(hover["row"]), builder.lane)
		match event.physical_keycode:
			KEY_C:
				builder.craft()
				get_viewport().set_input_as_handled()
			KEY_DELETE, KEY_BACKSPACE:
				if not builder.selection.is_empty():
					builder.break_selection()
					get_viewport().set_input_as_handled()
			KEY_R:
				builder.turn(it)
				get_viewport().set_input_as_handled()
			KEY_T:
				builder.flip(it)
				get_viewport().set_input_as_handled()
			KEY_Y:
				builder.fork(it)
				get_viewport().set_input_as_handled()
			KEY_F:
				if not it.is_empty() and it["t"] == "p":
					builder.step_inside.emit(it["ref"])
					get_viewport().set_input_as_handled()


func _update_selection(c: Dictionary) -> void:
	var loom := builder.loom
	builder.set_selection({
		"lane": builder.lane,
		"x0": clampi(mini(_sel_start["x"], c["x"]), 0, loom.length_steps() - 1),
		"x1": clampi(maxi(_sel_start["x"], c["x"]), 0, loom.length_steps() - 1),
		"r0": clampi(mini(_sel_start["row"], c["row"]), 0, loom.rows() - 1),
		"r1": clampi(maxi(_sel_start["row"], c["row"]), 0, loom.rows() - 1),
	})
