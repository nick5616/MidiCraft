class_name RingView
extends Node3D
## Precision on demand: one key puts a steady camera on the axis of the Ring,
## facing the active lane, so the lane reads as the prototype's 2D grid
## wrapped into a circle. Panning sideways is turning, and it never runs out:
## the loop wraps. The world keeps playing around you; only the active lane is
## drawn.
##
##   click empty      place a note (drag sunwise to stretch it)
##   drag a note      move it; grab its last cell and drag sideways to resize
##   click a note     hear it          double-click ore   step inside
##   right-drag       mine             shift-drag         select, then C to craft
##   WASD / arrows    turn and rise    wheel              zoom

var builder: Builder
var camera: Camera3D
var active := false
var zoom := 12.0 # meters of the lane visible top to bottom
var center := Vector2(0, 12) # x: the step in the middle of the view, y: height (m)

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
	add_child(camera)


## focus: the step you were looking at in first person. The view opens on it
## and stays put; without one it follows the Tide.
func enter(focus := -1.0) -> void:
	var ring := builder.ring
	active = true
	_follow = focus < 0.0
	zoom = clampf(ring.lane_r(builder.lane) * 1.1, 6.0, 16.0)
	var ph := ring.tide_step()
	center = Vector2(focus if focus >= 0.0 else maxf(ph, 0.0) + half_steps() - 2.0, (ring.home_row() + 0.5) * Ring.B + 1.5)
	ring.set_solo(builder.lane)
	_place_camera()
	camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func exit() -> void:
	active = false
	camera.current = false
	if builder.ring:
		builder.ring.show_grid(builder.lane, false)
		builder.ring.hide_ghost()
		builder.ring.set_solo(-1)
	builder.end_drag()


## Called when the lane changes while the view is open.
func lane_changed() -> void:
	if active and builder.ring:
		builder.ring.set_solo(builder.lane)
		builder.ring.show_grid(builder.lane, true)


## Half the view's width, in steps of the active lane.
func half_steps() -> float:
	var ring := builder.ring
	var r := ring.lane_r(builder.lane)
	var aspect := get_viewport().get_visible_rect().size.aspect()
	return atan(zoom * 0.5 * aspect / r) / TAU * ring.ring_steps()


func _place_camera() -> void:
	var ring := builder.ring
	if ring == null:
		return
	var r := ring.lane_r(builder.lane)
	center.x = fposmod(center.x, float(ring.ring_steps()))
	center.y = clampf(center.y, zoom * 0.5 - 1.0, maxf(zoom * 0.5 - 1.0, ring.height() - zoom * 0.5 + 1.0))
	camera.global_transform = ring.global_transform * Transform3D(Ring.basis_at(ring.angle(center.x)), Vector3(0, center.y, 0))
	camera.fov = rad_to_deg(2.0 * atan(zoom * 0.5 / r))
	camera.near = 0.3
	camera.far = r + 3.0
	ring.show_grid(builder.lane, true)


## Screen position of a local Ring point, for the HUD's labels.
func to_screen(local: Vector3) -> Vector2:
	var w := builder.ring.to_global(local)
	if camera.is_position_behind(w):
		return Vector2(-1e6, -1e6)
	return camera.unproject_position(w)


## Screen x of a step on the active lane (-1e6 when it's behind you).
func screen_x(step: float) -> float:
	return to_screen(builder.ring.point(step, center.y, builder.ring.lane_r(builder.lane))).x


## Screen y of a height on the active lane, at the middle of the view.
func screen_y(y: float) -> float:
	return to_screen(builder.ring.point(center.x, y, builder.ring.lane_r(builder.lane))).y


func _mouse_cell(pos: Vector2) -> Dictionary:
	var o := camera.project_ray_origin(pos)
	var n := camera.project_ray_normal(pos)
	return builder.ring.ray_cell(o, n, builder.lane)


func _process(delta: float) -> void:
	if not active or builder.ring == null:
		return
	var ring := builder.ring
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
		var arc := ring.step_arc(ring.lane_r(builder.lane))
		center += Vector2(pan.x * zoom / arc, pan.y * zoom) * delta
		_follow = false
	# Keep the Tide in view while it plays.
	var ph := ring.tide_step()
	if ph >= 0.0 and _follow and _press.is_empty():
		var hw := half_steps()
		if absf(ring.step_delta(center.x, ph)) > hw - 1.0:
			center.x = ph + hw - 2.0
	_place_camera()

	var mp := bot_mouse if Player.bot else get_viewport().get_mouse_position()
	var c := _mouse_cell(mp)
	hover = c if not c.is_empty() and c["inside"] else {}
	if _selecting and not c.is_empty():
		_update_selection(c)
	elif _mining and not hover.is_empty():
		var it := ring.item_at(hover["x"], ring.y_of(hover["row"]), builder.lane)
		if not it.is_empty():
			builder.mine(it)
	elif not _press.is_empty() and not c.is_empty():
		_drag_to(c)

	if hover.is_empty() or not builder.dragging().is_empty() or _selecting:
		ring.hide_ghost()
	else:
		var it := ring.item_at(hover["x"], ring.y_of(hover["row"]), builder.lane)
		if it.is_empty():
			var held := builder.held()
			var row: int = hover["row"]
			if held["k"] == "m" and not ring.is_drum() and builder.lock:
				row = ring.row_of(Scale.snap(ring.y_of(row), builder.graph.root, builder.graph.mode, Pattern.LO, Pattern.HI))
			ring.show_ghost(hover["x"], row, builder.lane, 1, Color(1, 0.95, 0.8))
		else:
			ring.show_ghost(it["x"], ring.row_of(it["y"]), it["lane"], builder.graph.item_len(it), Color(1, 1, 1))


func _drag_to(c: Dictionary) -> void:
	var ring := builder.ring
	var drag := builder.dragging()
	if drag.is_empty():
		return
	var it := ring.pattern().get_item(drag["id"])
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
		var l := clampi(int(c["x"]) - int(it["x"]) + 1, 1, ring.length_steps() - int(it["x"]))
		builder.drag_to({"l": l})
	else:
		var nx := clampi(int(drag["x0"]) + int(c["x"]) - int(_press["c"]["x"]), 0, ring.length_steps() - 1)
		var nrow := clampi(ring.row_of(drag["y0"]) + int(c["row"]) - int(_press["c"]["row"]), 0, ring.rows() - 1)
		var ny := ring.y_of(nrow)
		if it["t"] == "n" and not ring.is_drum() and builder.lock:
			ny = Scale.snap(ny, builder.graph.root, builder.graph.mode, Pattern.LO, Pattern.HI)
		builder.drag_to({"x": nx, "y": ny})


func _unhandled_input(event: InputEvent) -> void:
	if not active or builder.ring == null or not Player.accepts(event):
		return
	var ring := builder.ring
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
					var it := ring.item_at(c["x"], ring.y_of(c["row"]), builder.lane)
					if it.is_empty():
						var placed := builder.place(c["x"], c["row"], builder.lane)
						if not placed.is_empty():
							builder.begin_drag(placed, "size", true)
							_press = {"c": c, "moved": true, "fresh": true}
					else:
						var now := Ring.now()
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
							var it := ring.pattern().get_item(builder.dragging().get("id", ""))
							if not it.is_empty():
								ring.preview_item(it)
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
		var arc := ring.step_arc(ring.lane_r(builder.lane))
		center += Vector2(-event.relative.x * px / arc, event.relative.y * px)
		_follow = false
	elif event is InputEventKey and event.pressed and not event.echo and not event.ctrl_pressed:
		var it := {}
		if not hover.is_empty():
			it = ring.item_at(hover["x"], ring.y_of(hover["row"]), builder.lane)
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
	var ring := builder.ring
	builder.set_selection({
		"lane": builder.lane,
		"x0": clampi(mini(_sel_start["x"], c["x"]), 0, ring.length_steps() - 1),
		"x1": clampi(maxi(_sel_start["x"], c["x"]), 0, ring.length_steps() - 1),
		"r0": clampi(mini(_sel_start["row"], c["row"]), 0, ring.rows() - 1),
		"r1": clampi(maxi(_sel_start["row"], c["row"]), 0, ring.rows() - 1),
	})
