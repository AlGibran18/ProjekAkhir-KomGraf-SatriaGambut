# tests/gameplay_smoke_test.gd - Pengujian headless untuk simulasi dan alur tutorial Satria Gambut.
# Run: godot --headless --path . res://tests/gameplay_smoke_test.tscn
extends Node

const MISSION = preload("res://scenes/main_simulation.tscn")

var failures: int = 0

func _ready() -> void:
	call_deferred("_execute")

func _assert(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("FAIL: " + message)
	else:
		print("PASS: " + message)

func _execute() -> void:
	var start_usec: int = Time.get_ticks_usec()
	_check_tutorial_and_hotspot_progress()
	for level: int in range(3):
		var sim: GridSimulator = GridSimulator.new()
		add_child(sim)
		sim.initialize_level(level)
		_assert(sim.cells.size() == 256, "level %d has 256 grid cells" % (level + 1))
		_assert(GameState.initial_carbon_tons > 0.0, "initial carbon available")
		sim.auto_place_recommended_wells()
		_assert(GameState.placed_wells.size() == GameState.max_wells_allowed, "well count on level %d" % (level + 1))
		var first_well: Vector2i = GameState.placed_wells[0]
		var original_reserve: float = float(GameState.well_reserves[first_well])
		GameState.current_water = 0.0
		var delivered: float = GameState.refill_from_well(first_well, 120.0)
		_assert(delivered > 0.0 and float(GameState.well_reserves[first_well]) < original_reserve, "finite well reserve")
		sim.start_outbreak()
		_assert(GameState.active_fire_cells >= 1, "initial outbreak on level %d" % (level + 1))
		for pos: Vector2i in sim.cells:
			var cell: PeatCellData = sim.cells[pos]
			if not cell.is_burning() or not cell.has_ember():
				continue
			var player_water: float = GameState.current_water
			var ember: float = cell.subsurface_ember
			_assert(sim.apply_support_spray(pos, 100.0), "regu menyemprot api permukaan")
			_assert(not cell.is_burning() and cell.subsurface_ember == ember, "regu memadamkan permukaan dan mempertahankan bara")
			_assert(GameState.current_water == player_water, "regu tidak memakai air pemain")
			break
		var timing_start: int = Time.get_ticks_usec()
		for i: int in range(100):
			if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
				break
			sim._simulate_tick()
		print("BENCHMARK level %d, 100 ticks: %.2f ms" % [level + 1, float(Time.get_ticks_usec() - timing_start) / 1000.0])
		# Force a completed mission, verify score and victory state independently of random spread.
		GameState.set_game_phase(ToolEnums.GamePhase.ACTIVE_FPS)
		for cell: PeatCellData in sim.cells.values():
			cell.surface_fire = 0.0
			cell.subsurface_ember = 0.0
		GameState.station_safe = true
		sim._update_stats()
		sim._check_mission_outcome(false)
		_assert(GameState.current_phase == ToolEnums.GamePhase.VICTORY, "victory when all hazards cleared")
		_assert(GameState.mission_score >= 0 and GameState.mission_score <= 100, "score in expected range")
		_assert(GameState.mission_medal in ["EMAS", "PERAK", "PERUNGGU"], "medal assigned")
		# Force station loss, verify defeat.
		GameState.set_game_phase(ToolEnums.GamePhase.ACTIVE_FPS)
		GameState.station_safe = false
		sim._check_mission_outcome(false)
		_assert(GameState.current_phase == ToolEnums.GamePhase.DEFEAT, "station loss triggers defeat")
		sim.free()
	print("Total elapsed: %.2f ms" % (float(Time.get_ticks_usec() - start_usec) / 1000.0))
	if failures > 0:
		printerr("Smoke tests failed: %d" % failures)
		get_tree().quit(1)
	else:
		print("ALL SMOKE TESTS PASSED")
		get_tree().quit(0)

func _check_tutorial_and_hotspot_progress() -> void:
	GameState.current_level_index = 0
	GameState.set_game_phase(ToolEnums.GamePhase.PLANNING)
	var mission: MainSimulation = MISSION.instantiate() as MainSimulation
	add_child(mission)
	var sim: GridSimulator = mission.grid_simulator
	var director: MissionDirector = mission.mission_director
	var safe: Vector2i = Vector2i(3, 4)
	var first: Vector2i = Vector2i(4, 4)
	var second: Vector2i = Vector2i(5, 4)
	var spread: Vector2i = Vector2i(6, 4)
	sim.get_cell_data(first).ignite(40.0, 75.0)
	sim.get_cell_data(second).ignite()
	GameState.set_game_phase(ToolEnums.GamePhase.ACTIVE_FPS)
	sim._update_stats()
	_assert(director.objective_label.text == "0 / 2", "initial HUD counts both hotspots")
	sim.apply_continuous_tool(safe, ToolEnums.ToolType.SEMPROT_PERMUKAAN, 0.05)
	_assert(director.tutorial_step == 0, "spray on safe ground does not complete tutorial")
	sim.apply_continuous_tool(first, ToolEnums.ToolType.SEMPROT_PERMUKAAN, 0.6)
	_assert(director.tutorial_step == 1, "spraying active surface fire completes tutorial step")
	EventBus.thermal_mode_toggled.emit(true)
	GameState.current_tool = ToolEnums.ToolType.SEKAT_BAKAR
	sim._on_cell_clicked(first)
	_assert(sim.get_cell_data(first).has_ember() and not sim.get_cell_data(first).is_firebreak, "firebreak preserves buried embers and refuses unsafe ground")
	sim._on_cell_clicked(safe)
	_assert(director.tutorial_step == 3 and sim.get_cell_data(safe).is_firebreak, "safe firebreak advances tutorial")
	sim.get_cell_data(spread).ignite()
	sim._update_stats()
	_assert(director.objective_label.text == "0 / 3", "HUD includes newly ignited hotspots")
	sim.apply_continuous_tool(first, ToolEnums.ToolType.TOMBAK_GAMBUT, 0.1)
	_assert(director.tutorial_step == 3, "partial injection does not complete tutorial")
	sim.apply_continuous_tool(first, ToolEnums.ToolType.TOMBAK_GAMBUT, 3.0)
	_assert(director.tutorial_step == 4 and not sim.get_cell_data(first).is_active_hazard(), "successful injection completes tutorial")
	_assert(director.objective_label.text == "1 / 3", "HUD credits extinguished hotspot after spread")
	_assert(sim.player_cleared_hotspots.size() == 1, "completed hotspot unlocks tutorial helicopter")
	sim.get_cell_data(first).ignite()
	sim._update_stats()
	_assert(director.objective_label.text == "0 / 3", "reignition restores an active hotspot without adding a duplicate")
	mission.free()
