# simulation/model/grid_simulator.gd - Engine Cellular Automata perambatan api permukaan, bara bawah tanah, re-ignition, penempatan sumur air, dan kondisi menang/kalah Satria Gambut.
class_name GridSimulator
extends Node

@export var grid_width: int = 16
@export var grid_height: int = 16
@export var tick_interval_sec: float = 2.4

const AIR_DROP_HALF_LENGTH: int = 2
const AIR_DROP_HALF_WIDTH: int = 1

var cells: Dictionary = {}
var player_cleared_hotspots: Dictionary = {}
var observed_hotspots: Dictionary = {}
var helicopter_required_hotspots: int = 1
var helicopter_dispatched: bool
var helicopter_active_area: Rect2i
var crew_marked_ember: Vector2i = Vector2i(-1, -1)
var crew_reported_fires: Dictionary = {}
var tick_timer: float = 0.0
var outbreak_started: bool = false
var warned_subsurface_once: bool = false
var warned_empty_water_once: bool = false
var active_injection_pos: Vector2i = Vector2i(-1, -1)
# Pos pengamatan di sisi utara hutan; terbakar berarti misi perlindungan gagal.
var station_cell: Vector2i = Vector2i(8, 1)
var last_warning_tick: int = -999
var tick_count: int = 0

func _ready() -> void:
	EventBus.cell_clicked.connect(_on_cell_clicked)

func _process(delta: float) -> void:
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		return
	GameState.mission_elapsed_sec += delta
	tick_timer += delta
	if tick_timer >= tick_interval_sec:
		tick_timer = 0.0
		_simulate_tick()

func initialize_level(level_idx: int) -> void:
	GameState.load_level_config(level_idx)
	player_cleared_hotspots.clear()
	observed_hotspots.clear()
	helicopter_required_hotspots = GameState.current_level_index + 1
	helicopter_dispatched = false
	helicopter_active_area = Rect2i()
	GameState.total_cells = grid_width * grid_height
	outbreak_started = false
	warned_subsurface_once = false
	warned_empty_water_once = false
	active_injection_pos = Vector2i(-1, -1)
	tick_timer = 0.0
	tick_count = 0
	cells.clear()
	crew_marked_ember = Vector2i(-1, -1)
	crew_reported_fires.clear()

	var center_hazard: Vector2 = Vector2(float(grid_width) * 0.56, float(grid_height) * 0.62)
	for y in range(grid_height):
		for x in range(grid_width):
			var pos: Vector2i = Vector2i(x, y)
			var cell: PeatCellData = PeatCellData.new()
			cell.grid_pos = pos

			var dist_hazard: float = Vector2(float(x), float(y)).distance_to(center_hazard)
			var wave_a: float = sin(float(x) * 0.45 + float(level_idx)) * cos(float(y) * 0.40)
			var wave_b: float = cos(float(x - y) * 0.35)
			var dryness: float = clampf(1.0 - (dist_hazard / 8.5) + (wave_a * 0.16), 0.0, 1.0)

			if y <= 2:
				dryness = clampf(dryness * 0.45, 0.0, 0.45)

			cell.water_table = lerpf(-12.0, -76.0, dryness)
			cell.soil_moisture = lerpf(0.62, 0.10, dryness)
			cell.temperature = GameState.ambient_temperature + (wave_b * 1.5)
			cell.rainfall = GameState.global_rainfall_rate
			cell.peat_depth = clampf(1.2 + (dryness * 1.3) + (wave_a * 0.3), 0.8, 2.8)
			cell.carbon_tons = cell.peat_depth * 8.5
			cell.recalculate_pfvi()

			cells[pos] = cell
			EventBus.cell_state_updated.emit(pos, cell)

	GameState.initial_carbon_tons = _sum_carbon()
	_update_stats()

func _sum_carbon() -> float:
	var total: float = 0.0
	for item in cells.values():
		var cell: PeatCellData = item
		total += cell.carbon_tons
	return total

func toggle_well_at(pos: Vector2i) -> bool:
	if not cells.has(pos):
		return false
	var cell: PeatCellData = cells[pos]
	if cell.has_well:
		cell.has_well = false
		GameState.placed_wells.erase(pos)
		GameState.well_reserves.erase(pos)
		EventBus.well_removed.emit(pos)
		EventBus.cell_state_updated.emit(pos, cell)
		return true

	if GameState.placed_wells.size() >= GameState.max_wells_allowed:
		EventBus.educational_toast.emit("Maksimal %d Sumur Air! Klik sumur lama untuk memindahkannya." % GameState.max_wells_allowed, true)
		return false

	cell.has_well = true
	GameState.well_reserves[pos] = GameState.WELL_MAX_RESERVE
	GameState.placed_wells.append(pos)
	EventBus.well_placed.emit(pos)
	EventBus.cell_state_updated.emit(pos, cell)
	return true

func auto_place_recommended_wells() -> void:
	var existing: Array[Vector2i] = GameState.placed_wells.duplicate()
	for old_pos in existing:
		toggle_well_at(old_pos)

	var candidates: Array[Vector2i] = [
		Vector2i(4, 5),
		Vector2i(11, 5),
		Vector2i(4, 11)
	]
	for idx in range(mini(GameState.max_wells_allowed, candidates.size())):
		toggle_well_at(candidates[idx])

func start_outbreak() -> void:
	if GameState.placed_wells.is_empty():
		auto_place_recommended_wells()

	var ranked_cells: Array[PeatCellData] = []
	for pos in cells.keys():
		var cell: PeatCellData = cells[pos]
		if pos.y >= 5 and not cell.has_well and not cell.is_firebreak:
			ranked_cells.append(cell)

	ranked_cells.sort_custom(func(a: PeatCellData, b: PeatCellData) -> bool: return a.pfvi_score > b.pfvi_score)

	var spawned: int = 0
	var chosen_positions: Array[Vector2i] = []
	for candidate in ranked_cells:
		if spawned >= GameState.initial_fires_count:
			break
		var too_close: bool = false
		for cp in chosen_positions:
			if candidate.grid_pos.distance_to(cp) < 2.2:
				too_close = true
				break
		if too_close:
			continue
		candidate.ignite(90.0, 80.0)
		chosen_positions.append(candidate.grid_pos)
		EventBus.cell_state_updated.emit(candidate.grid_pos, candidate)
		EventBus.fire_ignited.emit(candidate.grid_pos)
		spawned += 1

	outbreak_started = true
	GameState.set_game_phase(ToolEnums.GamePhase.ACTIVE_FPS)
	_update_stats()
	EventBus.educational_toast.emit("WABAH KEBAKARAN! Gunakan [1] Sekat Bakar, [2] Semprot, [Tab] Thermal, dan [3] Tombak Gambut!", false)

func _simulate_tick() -> void:
	tick_count += 1
	_apply_well_hydration()
	var pending_ignitions: Array[Vector2i] = []
	var pending_ember_spreads: Array[Vector2i] = []

	for pos in cells.keys():
		var cell: PeatCellData = cells[pos]
		if not cell.is_active_hazard():
			continue

		if cell.is_burning():
			cell.soil_moisture = maxf(0.05, cell.soil_moisture - 0.012)
			cell.water_table = maxf(-80.0, cell.water_table - 0.35)
			cell.recalculate_pfvi()

			if cell.surface_fire >= 45.0:
				var intensity_factor: float = clampf(cell.surface_fire / 100.0, 0.4, 1.0)
				var neighbors: Array[Vector2i] = _get_neighbors(pos)
				for n_pos in neighbors:
					var n_cell: PeatCellData = cells[n_pos]
					if n_cell.is_firebreak or n_cell.has_well or n_cell.is_burning():
						continue

					var wind_offset: Vector2 = Vector2(n_pos - pos).normalized()
					var wind_alignment: float = maxf(0.0, wind_offset.dot(GameState.wind_direction))
					var risk_factor: float = clampf(n_cell.pfvi_score / 300.0, 0.0, 1.0)
					var wind_strength: float = clampf(GameState.wind_speed_kmh / 16.0, 0.35, 1.8)
					var rain_suppression: float = clampf(1.0 - GameState.global_rainfall_rate * 0.07, 0.25, 1.0)
					var base_chance: float = (0.012 + (wind_alignment * 0.10 * wind_strength) + (risk_factor * 0.08)) * GameState.spread_multiplier * rain_suppression * intensity_factor

					if n_cell.soil_moisture >= 0.36:
						n_cell.soil_moisture = maxf(0.20, n_cell.soil_moisture - (0.012 * (0.4 + wind_alignment)))
						n_cell.recalculate_pfvi()
					elif randf() < base_chance:
						pending_ignitions.append(n_pos)

		if cell.has_ember():
			cell.soil_moisture = maxf(0.04, cell.soil_moisture - 0.008)
			if cell.surface_fire <= 0.0 and cell.subsurface_ember >= 30.0 and cell.soil_moisture < 0.18 and randf() < (0.06 * GameState.spread_multiplier):
				cell.surface_fire = 50.0
				EventBus.cell_state_updated.emit(pos, cell)
				EventBus.educational_toast.emit("RE-IGNITION! Bara bawah gambut di petak (%d, %d) menyala kembali ke permukaan!" % [pos.x, pos.y], true)

			var neighbors_sub: Array[Vector2i] = _get_neighbors(pos)
			for sub_pos in neighbors_sub:
				var sub_cell: PeatCellData = cells[sub_pos]
				if sub_cell.has_ember() or sub_cell.is_firebreak or sub_cell.has_well:
					continue
				if sub_cell.pfvi_score >= 140.0 and sub_cell.soil_moisture < 0.24 and randf() < (0.025 * GameState.spread_multiplier * clampf(1.0 - GameState.global_rainfall_rate * 0.05, 0.3, 1.0)):
					pending_ember_spreads.append(sub_pos)

	var max_ignitions: int = 2 if GameState.current_level_index == 0 else 3
	var ignitions_applied: int = 0
	for ignite_pos in pending_ignitions:
		if ignitions_applied >= max_ignitions:
			break
		if cells.has(ignite_pos):
			var target: PeatCellData = cells[ignite_pos]
			if not target.is_burning():
				var ember_seed: float = 0.0
				if target.pfvi_score >= 151.0 or target.peat_depth >= 1.75:
					if GameState.current_level_index > 0 or randf() < 0.45:
						ember_seed = clampf(40.0 + (target.peat_depth * 12.0), 40.0, 70.0)
				target.ignite(55.0, ember_seed)
				EventBus.cell_state_updated.emit(ignite_pos, target)
				EventBus.fire_ignited.emit(ignite_pos)
				ignitions_applied += 1

	var max_ember_spreads: int = 2
	var ember_spreads_applied: int = 0
	for ember_pos in pending_ember_spreads:
		if ember_spreads_applied >= max_ember_spreads:
			break
		if cells.has(ember_pos):
			var target_sub: PeatCellData = cells[ember_pos]
			if not target_sub.has_ember():
				target_sub.subsurface_ember = 45.0
				EventBus.cell_state_updated.emit(ember_pos, target_sub)
				ember_spreads_applied += 1

	_update_stats()
	_check_station_status()
	_check_mission_outcome()

# Sumur menyuplai air ke petak sekitar secara bertahap, dengan cadangan terbatas.
func _apply_well_hydration() -> void:
	for well_pos in GameState.placed_wells:
		var reserve: float = float(GameState.well_reserves.get(well_pos, 0.0))
		if reserve <= 0.0:
			continue
		for y in range(maxi(0, well_pos.y - 3), mini(grid_height, well_pos.y + 4)):
			for x in range(maxi(0, well_pos.x - 3), mini(grid_width, well_pos.x + 4)):
				var pos: Vector2i = Vector2i(x, y)
				var distance: float = Vector2(pos - well_pos).length()
				if distance > GameState.WELL_INFLUENCE_RADIUS or reserve <= 0.0:
					continue
				var cell: PeatCellData = cells[pos]
				var strength: float = 1.0 - distance / (GameState.WELL_INFLUENCE_RADIUS + 0.01)
				var water_cost: float = 0.35 * strength
				water_cost = minf(water_cost, reserve)
				reserve -= water_cost
				cell.soil_moisture = minf(0.90, cell.soil_moisture + water_cost * 0.006)
				cell.water_table = minf(-10.0, cell.water_table + water_cost * 0.30)
				cell.recalculate_pfvi()
				EventBus.cell_state_updated.emit(pos, cell)
		GameState.well_reserves[well_pos] = reserve

func _check_station_status() -> void:
	if not GameState.station_safe or not cells.has(station_cell):
		return
	var protected: PeatCellData = cells[station_cell]
	if protected.is_active_hazard() or protected.is_burnt:
		GameState.station_safe = false
		EventBus.educational_toast.emit("DARURAT! Pos pengamatan terbakar. Perlindungan misi gagal!", true)
	elif GameState.active_fire_cells > 0 and tick_count - last_warning_tick >= 10:
		for pos in cells.keys():
			var cell: PeatCellData = cells[pos]
			if cell.is_active_hazard() and Vector2(pos - station_cell).length() <= 3.5:
				last_warning_tick = tick_count
				EventBus.educational_toast.emit("PERINGATAN! Api mendekati pos pengamatan utara!", true)
				break

func _get_neighbors(center: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var offsets: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(-1, 0),
		Vector2i(0, 1), Vector2i(0, -1)
	]
	for offset in offsets:
		var target: Vector2i = center + offset
		if cells.has(target):
			result.append(target)
	return result

func _on_cell_clicked(pos: Vector2i) -> void:
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		return
	if not cells.has(pos):
		return

	var cell: PeatCellData = cells[pos]
	if GameState.current_tool == ToolEnums.ToolType.SEKAT_BAKAR:
		if cell.make_firebreak():
			EventBus.cell_state_updated.emit(pos, cell)
			EventBus.tool_action_performed.emit(ToolEnums.ToolType.SEKAT_BAKAR, pos)
			_update_stats()
		elif cell.is_burning():
			EventBus.educational_toast.emit("Tidak bisa menggali parit saat api berkobar! Semprot [2] dahulu.", true)
		elif cell.has_ember():
			EventBus.educational_toast.emit("Tidak bisa membuat sekat di petak ini. Periksa kondisi gambut dengan Thermal [Tab].", true)

func apply_continuous_tool(pos: Vector2i, tool: ToolEnums.ToolType, delta: float) -> void:
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		cancel_injection()
		return
	if not cells.has(pos):
		cancel_injection()
		return

	var cell: PeatCellData = cells[pos]

	if tool == ToolEnums.ToolType.SEMPROT_PERMUKAAN:
		cancel_injection()
		if not GameState.consume_water(26.0 * delta):
			if not warned_empty_water_once:
				warned_empty_water_once = true
				EventBus.educational_toast.emit("Air habis! Mendekatlah ke Sumur Air biru di peta untuk mengisi ulang.", true)
			return
		warned_empty_water_once = false
		EventBus.tool_action_performed.emit(ToolEnums.ToolType.SEMPROT_PERMUKAAN, pos)
		var was_active: bool = cell.is_active_hazard()
		var surface_out_ember_remains: bool = cell.apply_surface_spray(85.0 * delta)
		_record_player_hotspot(pos, cell, was_active)
		EventBus.cell_state_updated.emit(pos, cell)
		if surface_out_ember_remains and not warned_subsurface_once:
			warned_subsurface_once = true
			EventBus.educational_toast.emit("Api permukaan padam, tapi bara masih aktif di kedalaman %.1f m! Tekan [Tab] Thermal & gunakan [3] Tombak Gambut!" % cell.peat_depth, true)
		_update_stats()
		_check_mission_outcome()

	elif tool == ToolEnums.ToolType.TOMBAK_GAMBUT:
		if not cell.has_ember() and not cell.is_burning():
			cancel_injection()
			return
		if not GameState.consume_water(32.0 * delta):
			cancel_injection()
			if not warned_empty_water_once:
				warned_empty_water_once = true
				EventBus.educational_toast.emit("Air habis! Isi ulang di Sumur Air terdekat.", true)
			return
		warned_empty_water_once = false
		active_injection_pos = pos
		var had_ember: bool = cell.has_ember()
		var finished: bool = cell.apply_peat_spear(0.65 * delta)
		_record_player_hotspot(pos, cell, true)
		EventBus.injection_progress_changed.emit(cell.injection_progress, not finished)
		EventBus.cell_state_updated.emit(pos, cell)
		if finished:
			active_injection_pos = Vector2i(-1, -1)
			EventBus.steam_burst_requested.emit(pos)
			if had_ember:
				EventBus.tool_action_performed.emit(ToolEnums.ToolType.TOMBAK_GAMBUT, pos)
				EventBus.educational_toast.emit("Injeksi air sukses! Bara di bawah tanah petak (%d, %d) padam tuntas." % [pos.x, pos.y], false)
		_update_stats()
		_check_mission_outcome()
	else:
		cancel_injection()

func _record_player_hotspot(pos: Vector2i, cell: PeatCellData, was_active: bool) -> void:
	if not was_active or cell.is_active_hazard() or player_cleared_hotspots.has(pos):
		return
	player_cleared_hotspots[pos] = true
	if player_cleared_hotspots.size() == helicopter_required_hotspots:
		EventBus.educational_toast.emit("Helikopter pemadam siap. Pilih sasaran di Peta Operasi [M].", false)

func can_request_helicopter(pos: Vector2i) -> bool:
	var cell: PeatCellData = get_cell_data(pos)
	return (GameState.current_phase == ToolEnums.GamePhase.ACTIVE_FPS
		and not helicopter_dispatched
		and player_cleared_hotspots.size() >= helicopter_required_hotspots
		and cell != null and cell.is_burning())

func helicopter_drop_area(target: Vector2i) -> Rect2i:
	var lower: Vector2i = target - Vector2i(AIR_DROP_HALF_LENGTH, AIR_DROP_HALF_WIDTH)
	var upper: Vector2i = target + Vector2i(AIR_DROP_HALF_LENGTH + 1, AIR_DROP_HALF_WIDTH + 1)
	return Rect2i(lower, upper - lower).intersection(Rect2i(0, 0, grid_width, grid_height))

func apply_helicopter_column(area: Rect2i, column: int) -> void:
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS or column < area.position.x or column >= area.end.x:
		return
	var affected: bool = false
	for row: int in range(area.position.y, area.end.y):
		var pos: Vector2i = Vector2i(column, row)
		var cell: PeatCellData = get_cell_data(pos)
		if cell == null or not cell.is_burning():
			continue
		cell.apply_surface_spray(100.0)
		cell.recalculate_pfvi()
		EventBus.cell_state_updated.emit(pos, cell)
		affected = true
	if affected:
		_update_stats()
		_check_mission_outcome()

func apply_support_spray(pos: Vector2i, power: float) -> bool:
	if GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS or power <= 0.0:
		return false
	var cell: PeatCellData = get_cell_data(pos)
	if cell == null or not cell.is_burning():
		return false
	cell.apply_surface_spray(power)
	EventBus.cell_state_updated.emit(pos, cell)
	if not cell.is_burning():
		_update_stats()
		_check_mission_outcome()
	return true

func cancel_injection() -> void:
	if active_injection_pos != Vector2i(-1, -1):
		if cells.has(active_injection_pos):
			var c: PeatCellData = cells[active_injection_pos]
			c.injection_progress = 0.0
		active_injection_pos = Vector2i(-1, -1)
	EventBus.injection_progress_changed.emit(0.0, false)

func _update_stats() -> void:
	var active_fires: int = 0
	var subsurface_only: int = 0
	var burned_count: int = 0
	var safe_count: int = 0
	var carbon_saved: float = 0.0
	var carbon_released: float = 0.0

	for pos in cells.keys():
		var cell: PeatCellData = cells[pos]
		if cell.is_active_hazard():
			observed_hotspots[pos] = true
			active_fires += 1
			carbon_released += cell.carbon_tons * 0.6
			if not cell.is_burning() and cell.has_ember():
				subsurface_only += 1
		elif cell.is_burnt:
			burned_count += 1
			carbon_released += cell.carbon_tons * 0.35
			carbon_saved += cell.carbon_tons * 0.65
		else:
			safe_count += 1
			carbon_saved += cell.carbon_tons

	GameState.active_fire_cells = active_fires
	GameState.subsurface_only_cells = subsurface_only
	GameState.burned_cells = burned_count
	GameState.safe_cells = safe_count
	GameState.carbon_saved_tons = carbon_saved
	GameState.carbon_released_tons = carbon_released
	EventBus.mission_stats_updated.emit(burned_count, safe_count, active_fires)

func _check_mission_outcome(persist_record: bool = true) -> void:
	if not outbreak_started or GameState.current_phase != ToolEnums.GamePhase.ACTIVE_FPS:
		return
	if not GameState.station_safe:
		cancel_injection()
		GameState.mission_notes = "Pos pengamatan tidak berhasil dilindungi."
		GameState.set_game_phase(ToolEnums.GamePhase.DEFEAT)
	elif GameState.active_fire_cells == 0:
		cancel_injection()
		_calculate_score()
		if persist_record:
			GameState.save_best_record()
		GameState.set_game_phase(ToolEnums.GamePhase.VICTORY)
	elif (GameState.burned_cells + GameState.active_fire_cells) > int(float(GameState.total_cells) * 0.50):
		cancel_injection()
		GameState.mission_notes = "Kerusakan lahan melampaui 50%."
		GameState.set_game_phase(ToolEnums.GamePhase.DEFEAT)

func _calculate_score() -> void:
	var safe_ratio: float = float(GameState.safe_cells) / maxf(1.0, float(GameState.total_cells))
	var carbon_ratio: float = GameState.carbon_saved_tons / maxf(1.0, GameState.initial_carbon_tons)
	var water_ratio: float = 1.0 - GameState.water_used_total / maxf(1.0, GameState.max_water_capacity * 2.0)
	var time_ratio: float = 1.0 - GameState.mission_elapsed_sec / 900.0
	var points: float = 45.0 * safe_ratio + 25.0 * carbon_ratio + 15.0 * clampf(water_ratio, 0.0, 1.0) + 15.0 * clampf(time_ratio, 0.0, 1.0)
	GameState.mission_score = clampi(roundi(points), 0, 100)
	GameState.mission_medal = "EMAS" if GameState.mission_score >= 85 else ("PERAK" if GameState.mission_score >= 70 else "PERUNGGU")
	GameState.mission_notes = "Pos pengamatan aman; seluruh hotspot padam."

func get_cell_data(pos: Vector2i) -> PeatCellData:
	return cells.get(pos, null)
