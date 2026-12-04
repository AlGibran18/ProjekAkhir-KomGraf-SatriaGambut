# scenes/main_simulation.gd - Pengendali scene simulasi utama Satria Gambut, mengorkestrasi transisi kamera sinematik Planning -> FPS -> Pause -> Evaluasi Misi.
class_name MainSimulation
extends Node3D

@onready var grid_simulator: GridSimulator = $GridSimulator
@onready var simulation_view_3d: SimulationView3D = $SimulationView3D
@onready var player: PlayerController3D = $PlayerController3D
@onready var tool_manager: ToolManager = $ToolManager
@onready var hud: HUD = $HUD
@onready var planning_overlay: PlanningOverlay = $UILayer/PlanningOverlay
@onready var pause_menu: PauseMenu = $UILayer/PauseMenu

const FirefighterTeammate = preload("res://simulation/npc/firefighter_teammate.gd")
const FirefightingHelicopter = preload("res://environment/vfx/firefighting_helicopter.gd")

var has_transitioned_from_planning: bool = false
var mission_director: MissionDirector
var weather_ambience: WeatherAmbience3D
var forest_audio: ForestAudioAmbience
var lightning_system: StormLightning3D
var cinematic_capture: CinematicCapture
var mission_telemetry: MissionTelemetry
var navigation_world_arrow: NavigationWorldArrow3D

func _ready() -> void:
	AudioManager.play_game_music()
	grid_simulator.initialize_level(GameState.current_level_index)
	simulation_view_3d.setup_view(grid_simulator)
	player.set_grid_simulator(grid_simulator)
	navigation_world_arrow = NavigationWorldArrow3D.new()
	navigation_world_arrow.name = "NavigationWorldArrow"
	navigation_world_arrow.initialize(player)
	player.add_child(navigation_world_arrow)

	var spawn_x: float = float(grid_simulator.grid_width / 2) * GameState.CELL_SIZE
	var spawn_z: float = 1.0 * GameState.CELL_SIZE
	player.set_spawn_position(Vector3(spawn_x, 0.25, spawn_z))
	_spawn_firefighter_team(spawn_x, spawn_z)

	weather_ambience = WeatherAmbience3D.new()
	weather_ambience.initialize(player, simulation_view_3d)
	simulation_view_3d.add_child(weather_ambience)

	forest_audio = ForestAudioAmbience.new()
	forest_audio.initialize(player, grid_simulator)
	add_child(forest_audio)

	lightning_system = StormLightning3D.new()
	lightning_system.initialize(forest_audio)
	add_child(lightning_system)

	hud.setup_hud(grid_simulator, player)
	hud.crew_order = _order_crew
	hud.helicopter_order = _request_helicopter
	planning_overlay.setup_planning(grid_simulator)
	pause_menu.set_resume_callback(func() -> void: player.activate_fps_camera())
	mission_director = MissionDirector.new()
	mission_director.initialize(grid_simulator, player)
	add_child(mission_director)

	cinematic_capture = CinematicCapture.new()
	cinematic_capture.initialize(player, hud, mission_director)
	add_child(cinematic_capture)

	mission_telemetry = MissionTelemetry.new()
	mission_telemetry.name = "MissionTelemetry"
	mission_telemetry.initialize(grid_simulator)
	add_child(mission_telemetry)

	EventBus.game_phase_changed.connect(_on_phase_changed)
	_on_phase_changed(GameState.current_phase)

func _spawn_firefighter_team(spawn_x: float, spawn_z: float) -> void:
	var west: Vector3 = Vector3(spawn_x - 4.5, 0.3, spawn_z)
	var east: Vector3 = Vector3(spawn_x + 4.5, 0.3, spawn_z)
	var rear_west: Vector3 = west + Vector3(-0.7, 0.0, -1.55)
	var rear_east: Vector3 = east + Vector3(0.7, 0.0, -1.55)
	match GameState.current_level_index:
		0:
			_add_teammate("Raka", FirefighterTeammate.Role.SPRAYER, west, 24.0, FirefighterTeammate.Sector.WEST, 440.0, 66.0)
			_add_teammate("Dina", FirefighterTeammate.Role.SPRAYER, east, 24.0, FirefighterTeammate.Sector.EAST, 560.0, 66.0)
			_add_teammate("Bayu", FirefighterTeammate.Role.SCOUT, rear_east, 24.0)
			_add_teammate("Sari", FirefighterTeammate.Role.LOOKOUT, rear_west, 5.0)
		1:
			var raka: FirefighterTeammate = _add_teammate("Raka", FirefighterTeammate.Role.SPRAYER, west, 5.0, FirefighterTeammate.Sector.WEST, 270.0, 46.0)
			var dina: FirefighterTeammate = _add_teammate("Dina", FirefighterTeammate.Role.SPRAYER, east, 5.0, FirefighterTeammate.Sector.EAST, 340.0, 46.0)
			raka.covers_well_corridor = true
			dina.covers_well_corridor = true
			var lookout: FirefighterTeammate = _add_teammate("Sari", FirefighterTeammate.Role.LOOKOUT, rear_east, 24.0)
			lookout.minimum_radius = 5.0
		_:
			_add_teammate("Raka", FirefighterTeammate.Role.SPRAYER, west, 4.0, FirefighterTeammate.Sector.ALL, 210.0, 34.0)
			_add_teammate("Bayu", FirefighterTeammate.Role.LOOKOUT, rear_west, 9.0, FirefighterTeammate.Sector.WEST)
			_add_teammate("Sari", FirefighterTeammate.Role.LOOKOUT, rear_east, 9.0, FirefighterTeammate.Sector.EAST)

func _add_teammate(
	crew_name: String, role: FirefighterTeammate.Role, spawn: Vector3, radius: float,
	sector: FirefighterTeammate.Sector = FirefighterTeammate.Sector.ALL, water: float = 0.0, power: float = 0.0
) -> FirefighterTeammate:
	var teammate: FirefighterTeammate = FirefighterTeammate.new()
	teammate.crew_name = crew_name
	teammate.simulator = grid_simulator
	teammate.player = player
	teammate.role = role
	if role != FirefighterTeammate.Role.SPRAYER:
		teammate.patrol_points = simulation_view_3d.get_outpost_patrol_loop()
	teammate.sector = sector
	teammate.radius = radius
	teammate.water_capacity = water
	teammate.spray_power = power
	teammate.position = spawn
	add_child(teammate)
	return teammate

func _request_helicopter(cell: Vector2i) -> String:
	if not grid_simulator.can_request_helicopter(cell):
		return "Helikopter belum siap atau sasaran sudah padam."
	grid_simulator.helicopter_dispatched = true
	var helicopter: FirefightingHelicopter = FirefightingHelicopter.new()
	helicopter.simulator = grid_simulator
	helicopter.drop_area = grid_simulator.helicopter_drop_area(cell)
	grid_simulator.helicopter_active_area = helicopter.drop_area
	helicopter.flight_row = cell.y
	add_child(helicopter)
	EventBus.educational_toast.emit("Helikopter menuju sasaran. Area jatuh air ditandai di peta.", false)
	return "Helikopter menuju petak (%d, %d)." % [cell.x, cell.y]

func _order_crew(cell: Vector2i) -> String:
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		return "Perintah hanya tersedia saat operasi."
	var requested_cell: PeatCellData = grid_simulator.get_cell_data(cell)
	if requested_cell == null or not requested_cell.is_burning():
		return "Pilih petak yang masih berapi."
	for node: Node in get_children():
		var teammate: FirefighterTeammate = node as FirefighterTeammate
		if teammate != null and teammate.can_prioritize(cell):
			return teammate.prioritize(cell)
	return "Hotspot di luar jangkauan regu pemadam."

func _on_phase_changed(new_phase: ToolEnums.GamePhase) -> void:
	match new_phase:
		ToolEnums.GamePhase.PLANNING:
			has_transitioned_from_planning = false
			simulation_view_3d.activate_planning_camera()
			player.release_mouse_cursor()
		ToolEnums.GamePhase.ACTIVE_FPS:
			if not has_transitioned_from_planning:
				has_transitioned_from_planning = true
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
				simulation_view_3d.transition_to_fps_camera(player.camera_node, func() -> void:
					if GameState.current_phase == ToolEnums.GamePhase.ACTIVE_FPS:
						player.activate_fps_camera()
				)
			else:
				player.activate_fps_camera()
		ToolEnums.GamePhase.PAUSED, ToolEnums.GamePhase.VICTORY, ToolEnums.GamePhase.DEFEAT, ToolEnums.GamePhase.ABORTED:
			player.release_mouse_cursor()
