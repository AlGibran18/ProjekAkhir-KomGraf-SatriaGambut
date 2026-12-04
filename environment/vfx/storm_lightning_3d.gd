# environment/vfx/storm_lightning_3d.gd - Petir 3D, kilatan bercahaya dan guntur tertunda.
class_name StormLightning3D
extends Node3D

var audio: ForestAudioAmbience
var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var next_strike_sec: float = 26.0
var clock: float = 0.0
var thunder_delay: float = -1.0
var flash_age: float = 1.0
var strike_strength: float = 0.0
var bolt: MeshInstance3D
var bolt_mesh: ImmediateMesh
var bolt_material: StandardMaterial3D
var flash_light: DirectionalLight3D

func initialize(sound: ForestAudioAmbience) -> void:
	audio = sound

func _ready() -> void:
	rng.randomize()
	next_strike_sec = rng.randf_range(18.0, 33.0)
	bolt = MeshInstance3D.new()
	bolt_mesh = ImmediateMesh.new()
	bolt.mesh = bolt_mesh
	bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bolt.visible = false
	add_child(bolt)
	bolt_material = StandardMaterial3D.new()
	bolt_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bolt_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	bolt_material.disable_fog = true
	bolt_material.albedo_color = Color(0.34, 0.60, 1.0)
	bolt_material.emission_enabled = true
	bolt_material.emission = Color(0.28, 0.58, 1.0)
	flash_light = DirectionalLight3D.new()
	flash_light.light_color = Color(0.72, 0.82, 1.0)
	flash_light.shadow_enabled = true
	flash_light.directional_shadow_max_distance = 90.0
	flash_light.visible = false
	add_child(flash_light)
	EventBus.game_phase_changed.connect(_on_game_phase_changed)

func _unhandled_input(event: InputEvent) -> void:
	if GameState.current_phase == ToolEnums.GamePhase.ACTIVE_FPS and event is InputEventKey:
		if event.pressed and not event.echo and event.keycode == KEY_F9:
			_trigger_strike()
			get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		return
	var rain: float = GameState.global_rainfall_rate
	clock += delta
	if clock >= next_strike_sec:
		clock = 0.0
		next_strike_sec = rng.randf_range(22.0, 45.0)
		if rain >= 4.0 and rng.randf() < clampf(rain / 11.0, 0.25, 0.93):
			_trigger_strike()
	if thunder_delay >= 0.0:
		thunder_delay -= delta
		if thunder_delay < 0.0 and audio != null:
			audio.play_thunder(strike_strength)
	var brightness: float = 0.0
	if flash_age < 0.30:
		flash_age += delta
		if flash_age < 0.085:
			brightness = 1.0
		elif flash_age >= 0.14 and flash_age < 0.24:
			brightness = 0.72
	_apply_flash(brightness)

func _on_game_phase_changed(phase: ToolEnums.GamePhase) -> void:
	if phase != ToolEnums.GamePhase.ACTIVE_FPS:
		flash_age = 1.0
		thunder_delay = -1.0
		_apply_flash(0.0)

func _apply_flash(brightness: float) -> void:
	bolt.visible = brightness > 0.0
	flash_light.visible = bolt.visible
	if bolt.visible:
		bolt_material.emission_energy_multiplier = 1.0 + 2.0 * brightness
		flash_light.light_energy = brightness * strike_strength * 0.52

func _trigger_strike() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return
	strike_strength = rng.randf_range(0.65, 1.0)
	thunder_delay = rng.randf_range(0.6, 2.5)
	flash_age = 0.0
	_generate_bolt(camera)
	_apply_flash(1.0)

func _generate_bolt(camera: Camera3D) -> void:
	var forward: Vector3 = -camera.global_basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD
	var right: Vector3 = forward.cross(Vector3.UP)
	var bottom: Vector3 = camera.global_position + forward * 78.0 + right * rng.randf_range(-19.0, 19.0)
	bottom.y = 18.0
	var top: Vector3 = bottom + Vector3.UP * 41.0 + right * rng.randf_range(-12.0, 12.0)
	flash_light.look_at(flash_light.global_position + (camera.global_position - top).normalized())
	bolt_mesh.clear_surfaces()
	bolt_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, bolt_material)
	var previous: Vector3 = top
	for index: int in range(1, 13):
		var point: Vector3 = top.lerp(bottom, float(index) / 12.0)
		point += right * rng.randf_range(-2.1, 2.1)
		_append_segment(previous, point, forward, 0.12)
		if index in [4, 7, 9]:
			var fork: Vector3 = point - Vector3.UP * 4.0 + right * rng.randf_range(-5.0, 5.0)
			_append_segment(point, fork, forward, 0.065)
			_append_segment(fork, fork - Vector3.UP * 3.0 + right * rng.randf_range(-3.0, 3.0), forward, 0.045)
		previous = point
	bolt_mesh.surface_end()

func _append_segment(start: Vector3, end: Vector3, forward: Vector3, width: float) -> void:
	var side: Vector3 = (end - start).cross(forward).normalized() * width
	var a: Vector3 = bolt.to_local(start - side)
	var b: Vector3 = bolt.to_local(start + side)
	var c: Vector3 = bolt.to_local(end - side)
	var d: Vector3 = bolt.to_local(end + side)
	for point: Vector3 in [a, b, c, c, b, d]:
		bolt_mesh.surface_add_vertex(point)
