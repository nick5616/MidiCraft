class_name FirstPersonBuild
extends Node
## Building in first person. The crosshair targets the active lane's plane;
## a ghost block shows where a note will land. Click to place (hold and sweep
## to stretch the note), right-click to mine, Shift-drag to select.

const REACH := 70.0

var builder: Builder
var player: Player
var enabled := true

var target := {} # placement cell in the active lane
var hover := {} # nearest existing item under the crosshair
var _mine_held := false
var _mine_t := 0.0
var _selecting := false
var _sel_start := {}


func setup(b: Builder, p: Player) -> void:
	builder = b
	player = p


func _ray() -> Array:
	var cam := player.camera
	var vp := cam.get_viewport()
	var c := vp.get_visible_rect().size * 0.5
	return [cam.project_ray_origin(c), cam.project_ray_normal(c)]


func _process(delta: float) -> void:
	var loom := builder.loom
	if loom == null:
		return
	if not enabled or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		loom.hide_ghost()
		return
	var r := _ray()
	hover = loom.pick(r[0], r[1], REACH)
	var c := loom.ray_cell(r[0], r[1], builder.lane)
	target = c if not c.is_empty() and c["inside"] and c["t"] <= REACH else {}

	var drag := builder.dragging()
	if not drag.is_empty() and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not c.is_empty():
		var it := loom.pattern().get_item(drag["id"])
		if not it.is_empty() and it["t"] == "n":
			var max_len := loom.length_steps() - int(it["x"])
			var l := clampi(int(c["x"]) - int(it["x"]) + 1, 1, max_len)
			builder.drag_to({"l": l})
	if _selecting and not c.is_empty():
		_update_selection(c)

	# Ghost
	var held := builder.held()
	if not hover.is_empty() and hover["lane"] == builder.lane and drag.is_empty():
		var it: Dictionary = hover["item"]
		loom.show_ghost(it["x"], loom.row_of(it["y"]), it["lane"], builder.graph.item_len(it), Color(1, 1, 1))
	elif not target.is_empty() and drag.is_empty():
		var row: int = target["row"]
		if held["k"] == "m" and not loom.is_drum() and builder.lock:
			row = loom.row_of(Scale.snap(loom.y_of(row), builder.graph.root, builder.graph.mode, Pattern.LO, Pattern.HI))
		var len := 1 if held["k"] == "m" else builder.graph.item_len({"t": "p", "ref": held["ref"], "ts": 1.0})
		var col: Color = Materials.INFO[held["m"]]["glow"] if held["k"] == "m" else builder.graph.pattern(held["ref"]).color
		loom.show_ghost(target["x"], row, builder.lane, len, col)
	else:
		loom.hide_ghost()

	if _mine_held:
		_mine_t -= delta
		if _mine_t <= 0.0 and not hover.is_empty():
			builder.mine(hover["item"])
			_mine_t = 0.18


func _unhandled_input(event: InputEvent) -> void:
	if not enabled or builder.loom == null or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	var loom := builder.loom
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if mb.shift_pressed and not target.is_empty():
					_selecting = true
					_sel_start = target
					_update_selection(target)
				elif not target.is_empty():
					var existing := loom.item_at(target["x"], loom.y_of(target["row"]), builder.lane)
					if existing.is_empty():
						var it := builder.place(target["x"], target["row"], builder.lane)
						if not it.is_empty() and it["t"] == "n":
							builder.begin_drag(it, "size", true)
					else:
						loom.preview_item(existing)
			else:
				_selecting = false
				builder.end_drag()
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_mine_held = mb.pressed
			_mine_t = 0.0
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_MIDDLE and mb.pressed:
			if not hover.is_empty():
				builder.pick(hover["item"])
			get_viewport().set_input_as_handled()
		elif mb.pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			builder.cycle_slot(-1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
			get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.ctrl_pressed:
			return
		var it: Dictionary = hover.get("item", {})
		match k.physical_keycode:
			KEY_F:
				if not it.is_empty() and it["t"] == "p":
					builder.step_inside.emit(it["ref"])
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


func _update_selection(c: Dictionary) -> void:
	var loom := builder.loom
	builder.set_selection({
		"lane": builder.lane,
		"x0": clampi(mini(_sel_start["x"], c["x"]), 0, loom.length_steps() - 1),
		"x1": clampi(maxi(_sel_start["x"], c["x"]), 0, loom.length_steps() - 1),
		"r0": clampi(mini(_sel_start["row"], c["row"]), 0, loom.rows() - 1),
		"r1": clampi(maxi(_sel_start["row"], c["row"]), 0, loom.rows() - 1),
	})
