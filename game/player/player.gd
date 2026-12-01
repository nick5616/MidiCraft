class_name Player
extends CharacterBody3D
## First-person walker. Double-tap Space to fly (Creative is always one
## toggle away). Building is handled by FirstPersonBuild.

const WALK := 5.0
const SPRINT := 9.5
const FLY := 10.0
const FLY_FAST := 26.0
const JUMP := 5.4
const GRAVITY := 16.0
const MOUSE_SENS := 0.0022
## The playtest bot drives the game with synthetic input tagged with this
## device id; while it runs, real mouse and keyboard events are ignored and
## the OS cursor is never grabbed.
const BOT_DEVICE := 4242
static var bot := false

var head: Node3D
var camera: Camera3D
var flying := false
var controls_enabled := true
var attuned := false

var _yaw := 0.0
var _pitch := 0.0
var _last_space := -1.0
var _bob := 0.0
var _moving := false


func _ready() -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = 0.35
	shape.height = 1.8
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position.y = 0.9
	add_child(cs)
	head = Node3D.new()
	head.position.y = 1.62
	add_child(head)
	camera = Camera3D.new()
	camera.fov = 72.0
	camera.near = 0.05
	camera.far = 1800.0
	head.add_child(camera)
	# You hear from where you stand, even while Ring view's camera floats
	# out in front of the Ring.
	var ear := AudioListener3D.new()
	head.add_child(ear)
	ear.make_current()
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.4


## True when first-person controls should respond (pointer captured, or the bot).
static func pointer_locked() -> bool:
	return bot or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


## Whether an input event should be acted on (in bot mode, only the bot's).
static func accepts(event: InputEvent) -> bool:
	return not bot or event.device == BOT_DEVICE


func look_at_point(p: Vector3) -> void:
	var d := p - head.global_position
	_yaw = atan2(-d.x, -d.z)
	_pitch = clampf(atan2(d.y, Vector2(d.x, d.z).length()), -1.5, 1.5)
	_apply_look()


func set_look(yaw: float, pitch: float) -> void:
	_yaw = yaw
	_pitch = pitch
	_apply_look()


func is_walking() -> bool:
	return _moving and is_on_floor() and not flying


func _apply_look() -> void:
	rotation = Vector3(0, _yaw, 0)
	head.rotation = Vector3(_pitch, 0, 0)


func _unhandled_input(event: InputEvent) -> void:
	if not controls_enabled or not Player.accepts(event):
		return
	if event is InputEventMouseMotion and Player.pointer_locked():
		_yaw -= event.relative.x * MOUSE_SENS
		_pitch = clampf(_pitch - event.relative.y * MOUSE_SENS, -1.55, 1.55)
		_apply_look()
	elif event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_SPACE:
		var now := Ring.now()
		if now - _last_space < 0.3:
			flying = not flying
			velocity.y = 0.0
			_last_space = -1.0
		else:
			_last_space = now


func _physics_process(delta: float) -> void:
	var input := Vector2.ZERO
	var up := 0.0
	if controls_enabled:
		if Input.is_physical_key_pressed(KEY_W):
			input.y -= 1
		if Input.is_physical_key_pressed(KEY_S):
			input.y += 1
		if Input.is_physical_key_pressed(KEY_A):
			input.x -= 1
		if Input.is_physical_key_pressed(KEY_D):
			input.x += 1
		if Input.is_physical_key_pressed(KEY_SPACE):
			up += 1
		if Input.is_physical_key_pressed(KEY_CTRL):
			up -= 1
	input = input.normalized()
	var fast := Input.is_physical_key_pressed(KEY_SHIFT) and controls_enabled
	var basis := Basis(Vector3.UP, _yaw)
	var wish := basis * Vector3(input.x, 0, input.y)
	_moving = wish.length() > 0.1

	if flying:
		var spd := FLY_FAST if fast else FLY
		if attuned:
			spd *= 1.2
		var target := wish * spd + Vector3.UP * up * spd * 0.8
		velocity = velocity.lerp(target, clampf(delta * 6.0, 0, 1))
	else:
		var spd := SPRINT if fast else WALK
		if attuned:
			spd *= 1.1
		var accel := 12.0 if is_on_floor() else 3.0
		var hv := Vector3(velocity.x, 0, velocity.z).lerp(wish * spd, clampf(delta * accel, 0, 1))
		velocity.x = hv.x
		velocity.z = hv.z
		velocity.y -= GRAVITY * delta
		if is_on_floor() and controls_enabled and Input.is_physical_key_pressed(KEY_SPACE) and velocity.y <= 0.1:
			velocity.y = JUMP
	move_and_slide()
	if global_position.y < -80.0:
		global_position.y = 20.0
		velocity = Vector3.ZERO

	# A gentle head bob while walking.
	if is_walking():
		_bob += delta * (11.0 if fast else 8.0)
	else:
		_bob = lerpf(_bob, roundf(_bob / PI) * PI, clampf(delta * 6.0, 0, 1))
	head.position.y = 1.62 + sin(_bob) * 0.035
