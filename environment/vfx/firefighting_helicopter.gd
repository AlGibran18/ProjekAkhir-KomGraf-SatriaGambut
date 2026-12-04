# environment/vfx/firefighting_helicopter.gd - Animasi lintasan helikopter dan jatuhnya air ke petak simulasi.
extends Node3D

const FLIGHT_HEIGHT: float = 24.0
const FLIGHT_SPEED: float = 15.0
const ENTRY_X: float = -9.0
const FALL_TIME: float = 1.16

var simulator: GridSimulator
var drop_area: Rect2i
var flight_row: int
var rotor: Node3D
var tail_rotor: Node3D
var elapsed: float
var next_drop_column: int
var next_impact_column: int

func _ready() -> void:
	next_drop_column = drop_area.position.x
	next_impact_column = next_drop_column
	position = Vector3(ENTRY_X, FLIGHT_HEIGHT, float(flight_row) * GameState.CELL_SIZE)
	_build_airframe()

func _process(delta: float) -> void:
	if GameState.current_phase == ToolEnums.GamePhase.PAUSED:
		return
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		queue_free()
		return
	elapsed += delta
	position.x = ENTRY_X + elapsed * FLIGHT_SPEED
	rotor.rotate_y(delta * 30.0)
	tail_rotor.rotate_z(delta * 45.0)
	while next_drop_column < drop_area.end.x and elapsed >= _release_time(next_drop_column):
		_spawn_water(next_drop_column)
		next_drop_column += 1
	while next_impact_column < drop_area.end.x and elapsed >= _release_time(next_impact_column) + FALL_TIME:
		simulator.apply_helicopter_column(drop_area, next_impact_column)
		next_impact_column += 1
		if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
			return
	if position.x > float(simulator.grid_width) * GameState.CELL_SIZE + 10.0 and next_impact_column >= drop_area.end.x and elapsed >= _release_time(drop_area.end.x - 1) + 1.5:
		queue_free()

func _exit_tree() -> void:
	if is_instance_valid(simulator):
		simulator.helicopter_active_area = Rect2i()

func _release_time(column: int) -> float:
	return (float(column) * GameState.CELL_SIZE - ENTRY_X) / FLIGHT_SPEED

func _spawn_water(column: int) -> void:
	var droplets: GPUParticles3D = GPUParticles3D.new()
	droplets.top_level = true
	droplets.amount = 105
	droplets.lifetime = 0.78
	droplets.one_shot = true
	droplets.explosiveness = 0.86
	droplets.emitting = false
	droplets.visibility_aabb = AABB(Vector3(-4.0, -27.0, -8.0), Vector3(8.0, 30.0, 16.0))
	var process: ParticleProcessMaterial = ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(GameState.CELL_SIZE * 0.44, 0.18, float(drop_area.size.y) * GameState.CELL_SIZE * 0.45)
	process.direction = Vector3.DOWN
	process.spread = 4.0
	process.initial_velocity_min = 10.0
	process.initial_velocity_max = 12.0
	process.gravity = Vector3.DOWN * 16.0
	process.particle_flag_align_y = true
	droplets.process_material = process
	var drop: QuadMesh = QuadMesh.new()
	drop.size = Vector2(0.14, 0.7)
	drop.material = preload("res://environment/vfx/water_drop.tres")
	droplets.draw_pass_1 = drop
	add_child(droplets)
	var center_row: float = float(drop_area.position.y + drop_area.end.y - 1) * 0.5
	droplets.global_position = Vector3(float(column) * GameState.CELL_SIZE, FLIGHT_HEIGHT - 0.65, center_row * GameState.CELL_SIZE)
	droplets.emitting = true
	droplets.finished.connect(droplets.queue_free)

func _build_airframe() -> void:
	var red: StandardMaterial3D = _paint(Color(0.92, 0.20, 0.10))
	var white: StandardMaterial3D = _paint(Color(0.92, 0.91, 0.81))
	var dark: StandardMaterial3D = _paint(Color(0.11, 0.14, 0.16))
	var glass: StandardMaterial3D = _paint(Color(0.08, 0.24, 0.32))
	glass.roughness = 0.20
	var fuselage: SphereMesh = SphereMesh.new()
	fuselage.radial_segments = 16
	fuselage.rings = 8
	_part(self, fuselage, red, Vector3.ZERO, Vector3(3.4, 1.45, 1.52))
	_part(self, fuselage, glass, Vector3(0.94, 0.17, 0), Vector3(1.35, 1.04, 1.39))
	_box(self, white, Vector3(-1.95, 0.21, 0), Vector3(2.6, 0.26, 0.26))
	_box(self, red, Vector3(-3.12, 0.51, 0), Vector3(0.34, 0.9, 0.23))
	_box(self, white, Vector3(-0.25, -0.61, 0), Vector3(1.42, 0.36, 0.82))
	for side: float in [-1.0, 1.0]:
		_box(self, dark, Vector3(0.05, -0.9, side * 0.81), Vector3(2.65, 0.09, 0.10))
		for x: float in [-0.76, 0.72]:
			_box(self, dark, Vector3(x, -0.66, side * 0.66), Vector3(0.09, 0.49, 0.10))
	rotor = Node3D.new()
	add_child(rotor)
	rotor.position.y = 0.97
	_box(rotor, dark, Vector3.ZERO, Vector3(5.25, 0.06, 0.19))
	_box(rotor, dark, Vector3.ZERO, Vector3(0.19, 0.06, 5.25))
	tail_rotor = Node3D.new()
	add_child(tail_rotor)
	tail_rotor.position = Vector3(-3.12, 0.62, 0.16)
	_box(tail_rotor, dark, Vector3.ZERO, Vector3(0.98, 0.08, 0.06))

func _paint(color: Color) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.65
	return material

func _box(parent: Node3D, material: Material, center: Vector3, dimensions: Vector3) -> void:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = dimensions
	_part(parent, mesh, material, center, Vector3.ONE)

func _part(parent: Node3D, mesh: Mesh, material: Material, center: Vector3, dimensions: Vector3) -> void:
	var piece: MeshInstance3D = MeshInstance3D.new()
	piece.mesh = mesh
	piece.material_override = material
	piece.position = center
	piece.scale = dimensions
	parent.add_child(piece)
