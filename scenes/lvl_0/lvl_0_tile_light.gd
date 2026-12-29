class_name TileCeilingLight
extends Level0GridMap.TileObject

const LIGHT_OFFSET_BELOW_TILE: float = 0.5

var ceiling_light: OmniLight3D

# Spawns the light just below the tile, since the tile mesh itself has no light source.
func _init(a_source: Level0GridMap, a_tile_index: Vector3i, a_orientation: Level0GridMap.Rotation) -> void:
	super._init(a_source, a_tile_index, a_orientation)
	ceiling_light = OmniLight3D.new()
	ceiling_light.shadow_enabled = true
	ceiling_light.position = source.map_to_local(tile_index) + Vector3(0.0, -LIGHT_OFFSET_BELOW_TILE, 0.0)
	source.add_child(ceiling_light)

# Removes the light from the grid map so a removed tile leaves no orphan light behind.
func destroy() -> void:
	super.destroy()
	source.remove_child(ceiling_light)
	ceiling_light.queue_free()

# Hides lights outside the player's view; they cannot be seen anyway and switching them off saves lighting cost.
func update(dt: float) -> void:
	super.update(dt)
	ceiling_light.visible = source._is_in_player_view(ceiling_light.global_position, 0.5, -10.0, 20.0, 80, 120)
