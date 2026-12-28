class_name TileFloorHole
extends Level0GridMap.TileObject

const _trigger_dist_1st: float = 5
var _trigger_1st: TriggerLite = null

var _player: Player = null

func _get_player() -> Player:
	if not _player:
		var level_root: LevelRoot = LevelRoot.get_root(source)
		_player = level_root.player
	return _player
	
func _init(a_source: Level0GridMap, a_tile_index: Vector3i, a_orientation: Level0GridMap.Rotation) -> void:
	super._init(a_source, a_tile_index, a_orientation)
	_trigger_1st = TriggerLite.new(a_source, "lvl_0_floor_hole_1st")
	

# Nothing of its own to free yet; kept so the blinking light can release its nodes once it owns any.
func destroy() -> void:
	super.destroy()

# Nothing of its own to update yet; kept as the hook for the blink timing.
func update(dt: float) -> void:
	super.update(dt)
	
	var distance_to_tile_sq: float = _get_player().global_position.distance_squared_to(tile_global_pos)
	if !_trigger_1st.has_triggered && distance_to_tile_sq < (_trigger_dist_1st * _trigger_dist_1st):
		_trigger_1st.trigger()
	
	
	
