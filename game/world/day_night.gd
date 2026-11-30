class_name DayNight
extends Node
## Light and air: physical sky, sun and moon, volumetric fog, grading.
## Time of day is driven by the world clock in bars, so dawn and dusk land on
## phrase boundaries (spec: "Time is tempo").

const DAY_BARS := 512.0 # one in-game day (about 20 min at 100 bpm), a multiple of 4-bar phrases
const NIGHT_SPEED := 2.0 # nights pass twice as fast
const GOLDEN_SPEED := 0.5 # the low-sun hours linger

var env: Environment
var world_env: WorldEnvironment
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var sky_mat: ProceduralSkyMaterial
# You arrive as the light turns gold: about two minutes of golden hour before
# the first sunset. 0 midnight, .25 sunrise, .5 noon, .75 sunset.
const ARRIVE := 0.70
var time_of_day := ARRIVE
var frozen := false
var fog_density := 0.0085

# Palettes, tuned golden hour first, then night, then day.
const DAY := {"top": Color(0.2, 0.42, 0.82), "horizon": Color(0.66, 0.78, 0.92), "ground": Color(0.42, 0.44, 0.38), "sun": Color(1.0, 0.96, 0.9), "fog": Color(0.7, 0.8, 0.92)}
const GOLD := {"top": Color(0.26, 0.4, 0.7), "horizon": Color(1.0, 0.7, 0.45), "ground": Color(0.5, 0.4, 0.32), "sun": Color(1.0, 0.68, 0.4), "fog": Color(0.98, 0.76, 0.58)}
const NIGHT := {"top": Color(0.012, 0.018, 0.05), "horizon": Color(0.05, 0.07, 0.14), "ground": Color(0.03, 0.03, 0.04), "sun": Color(0.55, 0.65, 0.95), "fog": Color(0.06, 0.08, 0.15)}


func setup(parent: Node3D) -> void:
	sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sun_angle_max = 18.0
	sky_mat.sun_curve = 0.08
	sky_mat.sky_curve = 0.12
	sky_mat.ground_curve = 0.04
	sky_mat.sky_cover = _stars()
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.ambient_light_sky_contribution = 0.7
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.95
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_strength = 0.85
	env.glow_bloom = 0.02
	env.glow_hdr_threshold = 1.2
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.ssao_enabled = true
	env.ssao_radius = 1.2
	env.ssao_intensity = 1.4
	env.sdfgi_enabled = true
	env.sdfgi_use_occlusion = true
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.4
	env.sdfgi_energy = 0.85
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = fog_density
	env.volumetric_fog_albedo = Color(0.9, 0.9, 0.92)
	env.volumetric_fog_anisotropy = 0.7
	env.volumetric_fog_length = 120.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_ambient_inject = 0.08
	env.volumetric_fog_sky_affect = 0.15
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.0014
	env.fog_aerial_perspective = 0.25
	env.fog_sky_affect = 0.25
	env.fog_height = -6.0
	env.fog_height_density = 0.05
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.04

	world_env = WorldEnvironment.new()
	world_env.environment = env
	parent.add_child(world_env)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 160.0
	sun.light_angular_distance = 0.8
	sun.shadow_blur = 1.2
	sun.light_volumetric_fog_energy = 1.6
	parent.add_child(sun)

	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_color = Color(0.55, 0.65, 0.95)
	moon.light_energy = 0.0
	moon.shadow_enabled = true
	moon.directional_shadow_max_distance = 80.0
	moon.light_volumetric_fog_energy = 0.8
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	parent.add_child(moon)
	apply()


## Advance by a number of bars on the world clock.
func advance_bars(bars: float) -> void:
	if frozen:
		return
	var e := elevation()
	var rate := NIGHT_SPEED if e < -0.05 else (GOLDEN_SPEED if e < 0.25 else 1.0)
	time_of_day = fposmod(time_of_day + bars * rate / DAY_BARS, 1.0)
	apply()


func skip(fraction: float) -> void:
	time_of_day = fposmod(time_of_day + fraction, 1.0)
	apply()


func sun_dir() -> Vector3:
	var th := (time_of_day - 0.25) * TAU
	var tilt := deg_to_rad(52.0)
	return Vector3(cos(th), sin(th) * sin(tilt), sin(th) * cos(tilt) * 0.8 + 0.25).normalized()


func elevation() -> float:
	return sun_dir().y


func is_night() -> bool:
	return elevation() < -0.05


func apply() -> void:
	var d := sun_dir()
	var e := d.y
	sun.transform = Transform3D(_look(-d), Vector3.ZERO)
	moon.transform = Transform3D(_look(Vector3(-d.x, absf(d.y) * 0.8 + 0.3, -d.z).normalized()), Vector3.ZERO)
	var day := smoothstep(-0.08, 0.1, e)
	var golden := 1.0 - smoothstep(0.06, 0.42, absf(e))
	var pal := {}
	for k in DAY:
		pal[k] = (DAY[k] as Color).lerp(GOLD[k], golden).lerp(NIGHT[k], 1.0 - day)
	sky_mat.sky_top_color = pal["top"]
	sky_mat.sky_horizon_color = pal["horizon"]
	sky_mat.ground_horizon_color = (pal["horizon"] as Color).lerp(pal["ground"], 0.5)
	sky_mat.ground_bottom_color = pal["ground"] * 0.5
	sky_mat.sky_cover_modulate = Color(1, 1, 1, clampf(1.0 - day * 1.6, 0.0, 1.0))
	sky_mat.sky_energy_multiplier = lerpf(0.5, 1.0, day)
	sun.light_energy = day * lerpf(1.9, 2.2, smoothstep(0.1, 0.6, e))
	sun.light_color = pal["sun"] if day > 0.5 else GOLD["sun"]
	sun.visible = day > 0.001
	moon.light_energy = (1.0 - day) * 0.5
	moon.visible = moon.light_energy > 0.001
	env.ambient_light_energy = lerpf(0.9, 0.7, day)
	env.ambient_light_color = Color(0.22, 0.28, 0.45)
	env.ambient_light_sky_contribution = lerpf(0.25, 0.7, day)
	RenderingServer.global_shader_parameter_set("night", 1.0 - day)
	env.fog_light_color = pal["fog"]
	env.fog_light_energy = lerpf(0.5, 0.9, day)
	env.volumetric_fog_emission = NIGHT["fog"] * 0.2 * (1.0 - day)
	env.volumetric_fog_density = fog_density * lerpf(1.0, 1.35, golden)
	env.tonemap_exposure = lerpf(1.5, 0.95, day)


func _look(dir: Vector3) -> Basis:
	var up := Vector3.UP
	if absf(dir.normalized().dot(up)) > 0.99:
		up = Vector3.FORWARD
	return Basis.looking_at(dir, up)


func _stars() -> ImageTexture:
	var img := Image.create(2048, 1024, false, Image.FORMAT_RGB8)
	img.fill(Color(0, 0, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	for i in 2600:
		var x := rng.randi_range(0, 2047)
		var y := rng.randi_range(0, 520)
		var b := pow(rng.randf(), 3.0)
		var c := Color(0.75 + 0.25 * b, 0.8 + 0.2 * b, 1.0) * (0.25 + b * 1.4)
		img.set_pixel(x, y, c)
		if b > 0.7:
			for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				img.set_pixel(clampi(x + o.x, 0, 2047), clampi(y + o.y, 0, 1023), c * 0.4)
	return ImageTexture.create_from_image(img)
