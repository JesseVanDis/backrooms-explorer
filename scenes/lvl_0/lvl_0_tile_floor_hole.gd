class_name TileFloorHole
extends Level0GridMap.TileObject

var _trigger: Trigger = null
var _player: Player = null
func _get_player() -> Player:
	if not _player:
		var level_root: LevelRoot = source.get_node("/root/root") as LevelRoot
		_player = level_root.player
	return _player
	
func _init(a_source: Level0GridMap, a_tile_index: Vector3i, a_orientation: Level0GridMap.Rotation) -> void:
	super._init(a_source, a_tile_index, a_orientation)

# Nothing of its own to free yet; kept so the blinking light can release its nodes once it owns any.
func destroy() -> void:
	super.destroy()

# Nothing of its own to update yet; kept as the hook for the blink timing.
func update(dt: float) -> void:
	super.update(dt)
