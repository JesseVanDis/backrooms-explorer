## [AI-DOC] Level 0 root that resolves its authored map before streaming chunks, precomputes shared visibility offsets asynchronously, and places/removes graphics and collision shapes around the player
## spec: scenes/lvl_0/docs/SPEC.md
## status: partial
## notes: also activates the landing AnimationTree behaviour when the falling player first hits the floor; resolves the Map child before preload-time chunk attachment

class_name Lvl_0
extends LevelRoot

@onready var _grid_map: Level0GridMap = $_viewport_container/_viewport/GridMap
var _map_generator: MapGenerator = MapGenerator.new()
var _did_hit_floor: bool = false


# Resolves the map before direct-start chunk loading so an invalid scene tree cannot leave startup retrying forever.
func _ready() -> void:
	super._ready()
	
	_player.add_behaviour("lvl_0_landing", "parameters/lvl_0_landing/request", {
							"player_max_look_freedom_degrees_v": 10.0,
							"player_max_look_freedom_degrees_h": 0.0,
							"player_movement_multiplier": 0.0,
							"actions_at_millisecond": [
								{600:  {"set_animation_speed": 0.13}},
								{1000: {"set_animation_speed": 0.3}},
								{2000: {"set_animation_speed": 1.0}}
							]
						})
	
	_load_section(_map_generator.generate_map(0, 0, 50, 50))
	

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:
	_handle_player_landing()

func _handle_player_landing() -> void:
	if _player:
		if !_did_hit_floor && _player.is_on_floor():
			_player.activate_behaviour("lvl_0_landing")
			_did_hit_floor = true

func _load_tile(global_x: int, global_y: int, pixel: MapGenerator.Pixel, _section: MapGenerator.Section) -> void:
	var ceiling_index: Vector3i = Vector3i(global_x, 1, global_y)
	var _center_index:  Vector3i = Vector3i(global_x, 0, global_y)
	var floor_index:   Vector3i = Vector3i(global_x, -1, global_y)
	
	# ceiling
	if (pixel & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_CEILING_LIGHT:
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CEILING_LIGHT, ceiling_index)
	elif (pixel & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_CEILING_LIGHT_BLINKING:
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CEILING_LIGHT, ceiling_index)
	else:
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CEILING, ceiling_index)
	
	
	# floor
	if MapGenerator.with_flag(pixel, MapGenerator.Pixel.FLAG_FLOOR_HOLE):
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CARPET_HOLE, floor_index)
	else:
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CARPET, floor_index)
			
	pass

func _load_section(section: MapGenerator.Section) -> void:
	for local_y: int in range(0, section.h):
		var y: int = local_y + section.y
		for local_x: int in range(0, section.w):
			var x: int = local_x + section.x
			_load_tile(x, y, section.get_pixel(x, y), section)
	
