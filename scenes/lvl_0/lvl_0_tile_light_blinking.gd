class_name TileCeilingLightBlinking
extends Level0GridMap.TileObject

const BLINK_INTERVAL_MIN: float = 0.05
const BLINK_INTERVAL_MAX: float = 0.5

var _blinking_timer: float = 0.0
var _is_on: bool = true
var _old_is_on: bool = false
var _audio_lamp_flick: AudioStreamPlayer3D = null

func _init(a_source: Level0GridMap, a_tile_index: Vector3i, a_orientation: Level0GridMap.Rotation) -> void:
	super._init(a_source, a_tile_index, a_orientation)
	_apply_visibility(_is_on)

# Nothing of its own to free yet; kept so the blinking light can release its nodes once it owns any.
func destroy() -> void:
	super.destroy()

# Nothing of its own to update yet; kept as the hook for the blink timing.
func update(dt: float) -> void:
	super.update(dt)
	
	_blinking_timer -= dt
	if _blinking_timer <= 0.0:
		_is_on = not _is_on
		_apply_visibility(_is_on)
		if _is_on and _audio_lamp_flick != null:
			_audio_lamp_flick.play()
		_blinking_timer = randf_range(BLINK_INTERVAL_MIN, BLINK_INTERVAL_MAX)
			
	_apply_visibility(_is_on)

func _apply_visibility(should_be_on: bool) -> void:
	if _old_is_on != should_be_on:
		var new_id: int = 0
		if should_be_on:
			new_id = source.mesh_library.find_item_by_name(Level0GridMap.MESH_NAME_CEILING_LIGHT)
		else:
			new_id = source.mesh_library.find_item_by_name(Level0GridMap.MESH_NAME_CEILING_LIGHT_OFF)
		source.set_cell_item(tile_index, new_id, source._get_grid_orientation(orientation))
	_old_is_on = should_be_on
	
