# simulation/npc/firefighter_teammate.gd - Regu pemadam offline untuk dukungan lapangan dan pemantauan pos.
extends CharacterBody3D

enum Role { SPRAYER, SCOUT, LOOKOUT }
enum Sector { ALL, WEST, EAST }

const NO_CELL: Vector2i = Vector2i(-1, -1)
const SPRAY_RANGE: float = 5.5
const WATER_RATE: float = 26.0
const REFILL_RATE: float = 70.0
const WALK_SPEED: float = 3.8
const PATH_PROBE: float = 1.45
const DETOUR_LENGTH: float = 1.10

var simulator: GridSimulator
var player: Node3D
var role: Role
var sector: Sector = Sector.ALL
var crew_name: String
var radius: float
var minimum_radius: float
var covers_well_corridor: bool
var water_capacity: float
var water: float
var spray_power: float
var target: Vector2i = NO_CELL
var scan_time: float = 0.0
var avatar: FirefighterAvatar3D
var marker: Label3D
var nameplate: Label3D
var supply_point: Vector3
var sprayed_this_frame: bool
var returning_for_water: bool
var last_activity: String
var patrol_points: PackedVector3Array
var patrol_index: int
var scan_progress: float
var scanning_cell: Vector2i = NO_CELL
var reported_cell: Vector2i = NO_CELL
var report_cooldown: float
var radio_time: float
var using_gear: bool
var gear_pose: float
var pointing_to_ember: bool
var last_guided_cell: Vector2i = NO_CELL
var priority_cell: Vector2i = NO_CELL
var blocked_cell: Vector2i = NO_CELL
var blocked_time: float
var approach_cell: Vector2i = NO_CELL
var approach_distance: float = INF
var approach_time: float
var detour_heading: Vector3 = Vector3.ZERO
var detour_end: Vector3
var last_walk_intent: Vector3 = Vector3.ZERO
var next_route_attempt: float

func _ready() -> void:
	supply_point = global_position
	water = water_capacity
	collision_layer = 0
	collision_mask = 5
	floor_snap_length = 0.3
	max_slides = 3
	var capsule: CapsuleShape3D = CapsuleShape3D.new()
	capsule.radius = 0.32
	capsule.height = 1.7
	var collider: CollisionShape3D = CollisionShape3D.new()
	collider.shape = capsule
	collider.position.y = 0.85
	add_child(collider)
	avatar = FirefighterAvatar3D.new()
	avatar.follows_player = false
	add_child(avatar)
	avatar.tool_mount.visible = role == Role.SPRAYER
	nameplate = Label3D.new()
	nameplate.position.y = 2.1
	nameplate.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	nameplate.font_size = 28
	add_child(nameplate)
	_show_activity(["Pemadam", "Pemandu Thermal", "Pengamat"][role])
	marker = Label3D.new()
	marker.top_level = true
	marker.text = "BARA • [Tab] Thermal"
	marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	marker.modulate = Color(1.0, 0.63, 0.25)
	marker.font_size = 28
	marker.hide()
	add_child(marker)
	EventBus.game_phase_changed.connect(_on_game_phase_changed)
	if role != Role.SPRAYER:
		_setup_observer_gear()
		var nearest: float = INF
		for index: int in range(patrol_points.size()):
			var distance: float = _horizontal_offset(patrol_points[index]).length_squared()
			if distance < nearest:
				nearest = distance
				patrol_index = index

func _on_game_phase_changed(phase: ToolEnums.GamePhase) -> void:
	if phase != ToolEnums.GamePhase.ACTIVE_FPS:
		velocity = Vector3.ZERO
		sprayed_this_frame = false
		avatar.set_action_state(ToolEnums.ToolType.SEMPROT_PERMUKAAN, false)
		marker.hide()

func _physics_process(delta: float) -> void:
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		return
	next_route_attempt = maxf(0.0, next_route_attempt - delta)
	blocked_time = maxf(0.0, blocked_time - delta)
	scan_time -= delta
	if scan_time <= 0.0:
		scan_time = 0.65
		_scan()
	var direction: Vector3 = Vector3.ZERO
	sprayed_this_frame = false
	using_gear = false
	pointing_to_ember = false
	match role:
		Role.SPRAYER:
			direction = _work_fireline(delta)
		Role.SCOUT:
			direction = _survey_embers(delta)
		Role.LOOKOUT:
			direction = _watch_sector(delta)
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		return
	avatar.set_action_state(ToolEnums.ToolType.SEMPROT_PERMUKAAN, sprayed_this_frame)
	if not direction.is_zero_approx():
		var facing: float = atan2(-direction.x, -direction.z)
		avatar.rotation.y = lerp_angle(avatar.rotation.y, facing, minf(1.0, delta * 8.0))
	velocity.x = direction.x * WALK_SPEED
	velocity.z = direction.z * WALK_SPEED
	velocity.y = velocity.y - 18.0 * delta if not is_on_floor() else 0.0
	move_and_slide()
	var motion: Vector3 = get_real_velocity()
	avatar.animate_movement(delta, Vector2(motion.x, motion.z).length_squared() > 0.1, false)
	if role != Role.SPRAYER:
		gear_pose = move_toward(gear_pose, 1.0 if using_gear or pointing_to_ember else 0.0, delta * 5.0)
		if not pointing_to_ember:
			avatar.right_arm.rotation.x = lerpf(avatar.right_arm.rotation.x, -1.75, gear_pose)
		if role == Role.SCOUT:
			var left_pose: float = -1.50 if pointing_to_ember else -1.2
			avatar.left_arm.rotation.x = lerpf(avatar.left_arm.rotation.x, left_pose, gear_pose)

func _work_fireline(delta: float) -> Vector3:
	if returning_for_water:
		return _resupply(delta)
	if _ground_is_burning(global_position):
		_show_activity("Mundur dari api")
		return _walk_direction(_horizontal_offset(supply_point).normalized(), true)
	if target == NO_CELL:
		_show_activity("Siaga sektor")
		var offset_to_base: Vector3 = _horizontal_offset(supply_point)
		return _walk_direction(offset_to_base.normalized()) if offset_to_base.length() > 1.2 else Vector3.ZERO
	var aim: Vector3 = _world_point(target, 0.55)
	var offset: Vector3 = _horizontal_offset(aim)
	if offset.length() > SPRAY_RANGE or not _can_spray(aim):
		_show_activity("Menuju prioritas" if target == priority_cell else "Mendekati tepi api")
		return _approach_target(offset, delta)
	approach_cell = NO_CELL
	var spent: float = minf(water, WATER_RATE * delta)
	if simulator.apply_support_spray(target, spray_power * spent / WATER_RATE):
		water -= spent
		_show_activity("Menyemprot")
		if offset.length_squared() > 0.01:
			avatar.look_at(avatar.global_position + offset, Vector3.UP)
		avatar.set_aim_target(aim, true)
		sprayed_this_frame = true
	if water <= 0.0:
		returning_for_water = true
		target = NO_CELL
	return Vector3.ZERO

func _resupply(delta: float) -> Vector3:
	var offset: Vector3 = _horizontal_offset(supply_point)
	var standing_in_fire: bool = _ground_is_burning(global_position)
	if _ground_is_burning(supply_point):
		_show_activity("Titik isi ulang terhalang api")
		return _walk_direction(-offset.normalized(), true) if standing_in_fire else Vector3.ZERO
	if offset.length() > 1.2:
		_show_activity("Kembali isi ulang")
		return _walk_direction(offset.normalized(), standing_in_fire)
	if standing_in_fire:
		_show_activity("Mundur dari api")
		return _walk_direction(offset.normalized(), true)
	_show_activity("Mengisi ulang")
	water = minf(water_capacity, water + REFILL_RATE * delta)
	if water >= water_capacity:
		returning_for_water = false
		approach_cell = NO_CELL
		scan_time = 0.0
		var queued: PeatCellData = simulator.get_cell_data(priority_cell)
		if queued != null and queued.is_burning():
			EventBus.educational_toast.emit("%s: air siap, bergerak ke hotspot prioritas." % crew_name, false)
	return Vector3.ZERO

func can_prioritize(cell: Vector2i) -> bool:
	return role == Role.SPRAYER and _covers_cell(cell)

func prioritize(cell: Vector2i) -> String:
	if priority_cell != cell:
		approach_cell = NO_CELL
	priority_cell = cell
	scan_time = 0.0
	if returning_for_water:
		return "%s sedang isi ulang. Sasaran masuk antrean." % crew_name
	target = cell
	return "%s menuju hotspot prioritas." % crew_name

func _scan() -> void:
	if returning_for_water:
		return
	var priority: PeatCellData = simulator.get_cell_data(priority_cell)
	if priority != null and priority.is_burning():
		target = priority_cell
		return
	priority_cell = NO_CELL
	var next_target: Vector2i = NO_CELL
	var best_distance: float = INF
	for pos: Vector2i in simulator.cells:
		var cell: PeatCellData = simulator.cells[pos]
		if not _covers_cell(pos) or (pos == blocked_cell and blocked_time > 0.0):
			continue
		match role:
			Role.SPRAYER:
				if not cell.is_burning():
					continue
			Role.SCOUT:
				if not cell.has_ember() or cell.is_burning():
					continue
			Role.LOOKOUT:
				if not cell.is_burning():
					continue
		var distance: float = global_position.distance_squared_to(_world_point(pos, 0.0))
		if distance < best_distance:
			next_target = pos
			best_distance = distance
	target = next_target

func _setup_observer_gear() -> void:
	var equipment: MeshInstance3D = MeshInstance3D.new()
	var casing: BoxMesh = BoxMesh.new()
	casing.size = Vector3(0.12, 0.18, 0.075)
	equipment.mesh = casing
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(0.14, 0.21, 0.24)
	equipment.material_override = material
	equipment.name = "ThermalScanner" if role == Role.SCOUT else "PatrolRadio"
	equipment.position = FirefighterAvatar3D.TOOL_GRIP + Vector3(0.0, -0.015, -0.05)
	avatar.right_arm.add_child(equipment)

func _survey_embers(delta: float) -> Vector3:
	var marked: PeatCellData = simulator.get_cell_data(simulator.crew_marked_ember)
	marker.visible = marked != null and marked.has_ember()
	if not marker.visible:
		simulator.crew_marked_ember = NO_CELL
		last_guided_cell = NO_CELL
	if _ground_is_burning(global_position):
		scan_progress = 0.0
		_show_activity("Mundur dari api")
		return _walk_direction(_horizontal_offset(supply_point).normalized(), true)
	var candidate: PeatCellData = simulator.get_cell_data(target)
	if candidate == null or not candidate.has_ember() or candidate.is_burning():
		target = NO_CELL
	if target != scanning_cell:
		scanning_cell = target
		scan_progress = 0.0
	if target == NO_CELL:
		return _patrol()
	var aim: Vector3 = _world_point(target, 1.1)
	var offset: Vector3 = _horizontal_offset(aim)
	if offset.length() > 8.0 or not _can_spray(aim):
		scan_progress = 0.0
		_show_activity("Mencari titik pindai")
		return _approach_target(offset, delta)
	approach_cell = NO_CELL
	_face_direction(offset)
	if simulator.crew_marked_ember == target:
		pointing_to_ember = player != null and global_position.distance_to(player.global_position) < 9.0
		_show_activity("Menunjuk arah bara" if pointing_to_ember else "Mengawasi bara bertanda")
		if pointing_to_ember and last_guided_cell != target:
			last_guided_cell = target
			EventBus.educational_toast.emit("%s: nyalakan Thermal [Tab], lalu pakai Tombak Gambut [3] di petak bertanda." % crew_name, false)
		return Vector3.ZERO
	using_gear = true
	_show_activity("Memindai gambut")
	scan_progress += delta
	if scan_progress >= 0.85:
		simulator.crew_marked_ember = target
		marker.global_position = _world_point(target, 1.6)
		marker.show()
		EventBus.educational_toast.emit("%s: bara ditemukan. Ikuti kotak merah muda di radar." % crew_name, false)
	return Vector3.ZERO

func _watch_sector(delta: float) -> Vector3:
	report_cooldown = maxf(0.0, report_cooldown - delta)
	if _ground_is_burning(global_position):
		radio_time = 0.0
		_show_activity("Mundur dari api")
		return _walk_direction(_horizontal_offset(supply_point).normalized(), true)
	var reported: PeatCellData = simulator.get_cell_data(reported_cell)
	if reported_cell != NO_CELL and (reported == null or not reported.is_burning()):
		reported_cell = NO_CELL
		radio_time = 0.0
		simulator.crew_reported_fires.erase(crew_name)
	if radio_time > 0.0:
		radio_time -= delta
		using_gear = true
		_show_activity("Melapor lewat radio")
		if reported_cell != NO_CELL:
			_face_direction(_horizontal_offset(_world_point(reported_cell, 0.0)))
		return Vector3.ZERO
	var candidate: PeatCellData = simulator.get_cell_data(target)
	if candidate != null and candidate.is_burning() and target != reported_cell and report_cooldown <= 0.0:
		reported_cell = target
		radio_time = 1.2
		report_cooldown = 12.0
		simulator.crew_reported_fires[crew_name] = reported_cell
		var area: String = "barat" if target.x < simulator.station_cell.x else "timur"
		EventBus.educational_toast.emit("%s: hotspot sektor %s, petak (%d, %d)." % [crew_name, area, target.x, target.y], true)
		return Vector3.ZERO
	return _patrol()

func _patrol() -> Vector3:
	if patrol_points.is_empty():
		_show_activity("Siaga")
		return Vector3.ZERO
	var waypoint: Vector3 = patrol_points[patrol_index]
	if _horizontal_offset(waypoint).length_squared() <= 0.65 * 0.65:
		patrol_index = (patrol_index + 1) % patrol_points.size()
		waypoint = patrol_points[patrol_index]
		detour_heading = Vector3.ZERO
		next_route_attempt = 0.0
	if _ground_is_burning(waypoint):
		_show_activity("Jalur patroli terhalang api")
		return Vector3.ZERO
	var direction: Vector3 = _walk_direction(_horizontal_offset(waypoint).normalized())
	_show_activity("Patroli keliling posko" if not direction.is_zero_approx() else "Menunggu jalur aman")
	return direction

func _face_direction(direction: Vector3) -> void:
	if direction.length_squared() > 0.01:
		avatar.look_at(avatar.global_position + direction, Vector3.UP)

func _covers_cell(pos: Vector2i) -> bool:
	var station: Vector2i = simulator.station_cell
	if sector == Sector.WEST and pos.x >= station.x:
		return false
	if sector == Sector.EAST and pos.x < station.x:
		return false
	var distance: float = Vector2(pos - station).length()
	if distance < minimum_radius:
		return false
	if distance <= radius:
		return true
	if not covers_well_corridor or distance > 12.0:
		return false
	for well: Vector2i in GameState.placed_wells:
		var nearest: Vector2 = Geometry2D.get_closest_point_to_segment(Vector2(pos), Vector2(station), Vector2(well))
		if nearest.distance_to(Vector2(pos)) <= 2.0:
			return true
	return false

func _show_activity(activity: String) -> void:
	if activity != last_activity:
		last_activity = activity
		nameplate.text = "%s\n%s" % [crew_name, activity]

func _world_point(pos: Vector2i, height: float) -> Vector3:
	return Vector3(float(pos.x) * GameState.CELL_SIZE, height, float(pos.y) * GameState.CELL_SIZE)

func _horizontal_offset(point: Vector3) -> Vector3:
	return Vector3(point.x - global_position.x, 0.0, point.z - global_position.z)

func _ground_cell(point: Vector3) -> Vector2i:
	return Vector2i(roundi(point.x / GameState.CELL_SIZE), roundi(point.z / GameState.CELL_SIZE))

func _ground_is_burning(point: Vector3) -> bool:
	var cell: PeatCellData = simulator.get_cell_data(_ground_cell(point))
	return cell != null and cell.is_burning()

func _can_spray(aim: Vector3) -> bool:
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * 1.25, aim, collision_mask
	)
	return get_world_3d().direct_space_state.intersect_ray(ray).is_empty()

func _approach_target(offset: Vector3, delta: float) -> Vector3:
	var distance: float = offset.length()
	if target != approach_cell or distance < approach_distance - 0.35:
		approach_cell = target
		approach_distance = distance
		approach_time = 0.0
	approach_time += delta
	if approach_time >= 3.5:
		if target == priority_cell:
			EventBus.educational_toast.emit("%s: jalur ke sasaran terhalang. Pilih hotspot lain." % crew_name, true)
			priority_cell = NO_CELL
		blocked_cell = target
		blocked_time = 8.0
		target = NO_CELL
		approach_cell = NO_CELL
		scan_time = 0.0
		return Vector3.ZERO
	return _walk_direction(offset.normalized())

func _walk_direction(forward: Vector3, escaping: bool = false) -> Vector3:
	if forward.is_zero_approx():
		if not escaping:
			return Vector3.ZERO
		forward = Vector3.BACK
	if not last_walk_intent.is_zero_approx() and last_walk_intent.dot(forward) < -0.25:
		detour_heading = Vector3.ZERO
		next_route_attempt = 0.0
	last_walk_intent = forward
	if not detour_heading.is_zero_approx():
		if _horizontal_offset(detour_end).dot(detour_heading) > 0.12 and _can_walk(detour_heading, 0.42, escaping):
			return detour_heading
	if next_route_attempt > 0.0:
		return Vector3.ZERO
	if _can_walk(forward, PATH_PROBE, escaping):
		detour_heading = Vector3.ZERO
		return forward
	if not detour_heading.is_zero_approx() and _can_walk(detour_heading, DETOUR_LENGTH, escaping):
		detour_end = global_position + detour_heading * DETOUR_LENGTH
		return detour_heading
	var contact: KinematicCollision3D = KinematicCollision3D.new()
	var sweep_start: Transform3D = global_transform.translated(Vector3.UP * 0.08)
	var options: Array[Vector3] = []
	if test_move(sweep_start, forward * PATH_PROBE, contact):
		var normal: Vector3 = contact.get_normal()
		var tangent: Vector3 = Vector3(-normal.z, 0.0, normal.x).normalized()
		if tangent.dot(forward) < 0.0:
			tangent = -tangent
		options.append(tangent)
		options.append(-tangent)
	for angle: float in [PI / 4.0, -PI / 4.0, PI / 2.0, -PI / 2.0, PI * 0.75, -PI * 0.75, PI]:
		options.append(forward.rotated(Vector3.UP, angle))
	for direction: Vector3 in options:
		if direction.is_zero_approx() or not _can_walk(direction, DETOUR_LENGTH, escaping):
			continue
		detour_heading = direction
		detour_end = global_position + direction * DETOUR_LENGTH
		return direction
	next_route_attempt = 0.25
	return Vector3.ZERO

func _can_walk(direction: Vector3, distance: float, escaping: bool) -> bool:
	for fraction: float in [0.5, 1.0]:
		var sample: Vector3 = global_position + direction * distance * fraction
		var cell: PeatCellData = simulator.get_cell_data(_ground_cell(sample))
		if cell == null or (not escaping and cell.is_burning()):
			return false
	var sweep_start: Transform3D = global_transform.translated(Vector3.UP * 0.08)
	return not test_move(sweep_start, direction * distance)
