class_name TileFloorHole
extends Level0GridMap.TileObject

const _trigger_1_dist_intro: float = 5
var _trigger_1_intro: TriggerLite = null

const _trigger_2_dist_outro: float = 8
var _trigger_2_outro: TriggerLite = null


var _player: Player = null
var _lvl0: Lvl_0 = null

func _get_lvl0() -> Lvl_0:
	if not _lvl0:
		var level_root: LevelRoot = LevelRoot.get_root(source)
		if level_root is Lvl_0:
			_lvl0 = level_root as Lvl_0
	assert(_lvl0 != null)
	return _lvl0

func _get_player() -> Player:
	if not _player:
		var level_root: LevelRoot = LevelRoot.get_root(source)
		_player = level_root.player
	return _player
	
func _init(a_source: Level0GridMap, a_tile_index: Vector3i, a_orientation: Level0GridMap.Rotation) -> void:
	super._init(a_source, a_tile_index, a_orientation)
	_trigger_1_intro = TriggerLite.new(a_source, "lvl_0_floor_hole_trigger_1", TriggerLite.Mode.PlayerVoice_PushFront)
	_trigger_1_intro.sounds = _get_lvl0().triggers_hole_1st_intro_sounds
	_trigger_2_outro = TriggerLite.new(a_source, "lvl_0_floor_hole_trigger_2", TriggerLite.Mode.PlayerVoice_PushFront)
	_trigger_2_outro.sounds = _get_lvl0().triggers_hole_1st_leave_sounds

# Nothing of its own to free yet; kept so the blinking light can release its nodes once it owns any.
func destroy() -> void:
	super.destroy()

# Nothing of its own to update yet; kept as the hook for the blink timing.
func update(dt: float) -> void:
	super.update(dt)
	
	var distance_to_tile_sq: float = _get_player().global_position.distance_squared_to(tile_global_pos)
	if !_trigger_1_intro.has_triggered && distance_to_tile_sq < (_trigger_1_dist_intro * _trigger_1_dist_intro):
		# print("TRIGGER INTRO!!!: " + str(distance_to_tile_sq))
		_trigger_1_intro.trigger()
	
	if _trigger_1_intro.has_triggered && !_trigger_2_outro.has_triggered:
		var frame_index_current: int = Engine.get_process_frames()
		var frame_index: int        = _get_player().get_stored_int("lvl_0_floor_hole_frame", -1)
		var nearest_distance: float = _get_player().get_stored_float("lvl_0_floor_hole_nearest_distance_sq", UtilsMath.FLOAT_MAX)
		if frame_index_current == frame_index:
			if distance_to_tile_sq < nearest_distance:
				_get_player().store_float("lvl_0_floor_hole_nearest_distance_sq", distance_to_tile_sq, true)
		else:
			# print("nearest hole: " + str(nearest_distance))
			if nearest_distance != UtilsMath.FLOAT_MAX && nearest_distance > (_trigger_2_dist_outro * _trigger_2_dist_outro):
				_trigger_2_outro.trigger()
			_get_player().store_int("lvl_0_floor_hole_frame", frame_index_current)
			_get_player().store_float("lvl_0_floor_hole_nearest_distance_sq", distance_to_tile_sq, true)
	
	
