class_name Lvl_0
extends LevelRoot

@onready var _grid_map: Level0GridMap = $_viewport_container/_viewport/GridMap
var _map_generator: MapGenerator = MapGenerator.new()
var _did_hit_floor: bool = false
var _map: Dictionary = {} # [Vector2i, Pixel]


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
	
	_load_section(_map_generator.generate_map(0, 0, 70, 70))
	

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:
	_handle_player_landing()

func _handle_player_landing() -> void:
	if _player:
		if !_did_hit_floor && _player.is_on_floor():
			_player.activate_behaviour("lvl_0_landing")
			_did_hit_floor = true

# Exposes the complete map-generator pixel bitmask to diagnose Level 0 tile interpretation.
func _load_tile(tile_index: Vector2i, pixel: MapGenerator.Pixel, _section: MapGenerator.Section) -> void:
	# print("pixel: 0x%016X" % pixel)
	var ceiling_index: Vector3i = Vector3i(tile_index.x, 1, tile_index.y)
	var _center_index:  Vector3i = Vector3i(tile_index.x, 0, tile_index.y)
	var floor_index:   Vector3i = Vector3i(tile_index.x, -1, tile_index.y)
	
	# ceiling
	var is_empty_tile: bool = (pixel & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_EMPTY
	if (pixel & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_CEILING_LIGHT:
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CEILING_LIGHT, ceiling_index)
		is_empty_tile = true
	elif (pixel & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_CEILING_LIGHT_BLINKING:
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CEILING_LIGHT, ceiling_index)
		is_empty_tile = true
	else:
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CEILING, ceiling_index)
	
	# floor
	if is_empty_tile && MapGenerator.has_flag(pixel, MapGenerator.Pixel.FLAG_FLOOR_HOLE):
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CARPET_HOLE, floor_index)
	else:
		_grid_map.add_tile(Level0GridMap.MESH_NAME_CARPET, floor_index)
	
	# walls
	if (pixel & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_WALL:
		# var pc: MapGenerator.Pixel = _map.get(Vector2i(tile_index.x, tile_index.y), MapGenerator.Pixel.INVALID)
		var pn: MapGenerator.Pixel = _map.get(Vector2i(tile_index.x, tile_index.y - 1), MapGenerator.Pixel.INVALID)
		var ps: MapGenerator.Pixel = _map.get(Vector2i(tile_index.x, tile_index.y + 1), MapGenerator.Pixel.INVALID)
		var pe: MapGenerator.Pixel = _map.get(Vector2i(tile_index.x + 1, tile_index.y), MapGenerator.Pixel.INVALID)
		var pw: MapGenerator.Pixel = _map.get(Vector2i(tile_index.x - 1, tile_index.y), MapGenerator.Pixel.INVALID)
		var wall_n: bool = (pn & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_WALL
		var wall_e: bool = (pe & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_WALL
		var wall_s: bool = (ps & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_WALL
		var wall_w: bool = (pw & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_WALL
		
		var has_top_gap: bool = MapGenerator.has_flag(pixel, MapGenerator.Pixel.FLAG_WALL_TOP_GAP)
		
		var mesh_name: String = ""
		var rotation: Level0GridMap.Rotation = Level0GridMap.Rotation.DEG_0
		
		if  ( wall_n &&  wall_s &&  wall_e &&  wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_X; rotation = Level0GridMap.Rotation.DEG_0
		elif( wall_n &&  wall_s &&  wall_e && !wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_T; rotation = Level0GridMap.Rotation.DEG_270
		elif( wall_n &&  wall_s && !wall_e &&  wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_T; rotation = Level0GridMap.Rotation.DEG_90
		elif( wall_n &&  wall_s && !wall_e && !wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_I; rotation = Level0GridMap.Rotation.DEG_90
		elif( wall_n && !wall_s &&  wall_e &&  wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_T; rotation = Level0GridMap.Rotation.DEG_0
		elif( wall_n && !wall_s &&  wall_e && !wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_L; rotation = Level0GridMap.Rotation.DEG_270
		elif( wall_n && !wall_s && !wall_e &&  wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_L; rotation = Level0GridMap.Rotation.DEG_0
		elif( wall_n && !wall_s && !wall_e && !wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_E; rotation = Level0GridMap.Rotation.DEG_90
		elif(!wall_n &&  wall_s &&  wall_e &&  wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_T; rotation = Level0GridMap.Rotation.DEG_180
		elif(!wall_n &&  wall_s &&  wall_e && !wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_L; rotation = Level0GridMap.Rotation.DEG_180
		elif(!wall_n &&  wall_s && !wall_e &&  wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_L; rotation = Level0GridMap.Rotation.DEG_90
		elif(!wall_n &&  wall_s && !wall_e && !wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_E; rotation = Level0GridMap.Rotation.DEG_270
		elif(!wall_n && !wall_s &&  wall_e &&  wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_I; rotation = Level0GridMap.Rotation.DEG_0
		elif(!wall_n && !wall_s &&  wall_e && !wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_E; rotation = Level0GridMap.Rotation.DEG_0
		elif(!wall_n && !wall_s && !wall_e &&  wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_E; rotation = Level0GridMap.Rotation.DEG_180
		elif(!wall_n && !wall_s && !wall_e && !wall_w): mesh_name = Level0GridMap.MESH_NAME_WALL_X; rotation = Level0GridMap.Rotation.DEG_0
		
		if has_top_gap:
			if mesh_name == Level0GridMap.MESH_NAME_WALL_I: mesh_name = Level0GridMap.MESH_NAME_LOWWALL_I
			if mesh_name == Level0GridMap.MESH_NAME_WALL_E: mesh_name = Level0GridMap.MESH_NAME_LOWWALL_E
		
		# edge cases
		if mesh_name == Level0GridMap.MESH_NAME_WALL_T:
			var lowend_1: bool = false
			var lowend_2: bool = false
			var lowend_3: bool = false
			lowend_2 = lowend_2 || (rotation == Level0GridMap.Rotation.DEG_0 && wall_n && MapGenerator.has_flag(pn, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_2 = lowend_2 || (rotation == Level0GridMap.Rotation.DEG_180 && wall_s && MapGenerator.has_flag(ps, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_2 = lowend_2 || (rotation == Level0GridMap.Rotation.DEG_270 && wall_e && MapGenerator.has_flag(pe, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_2 = lowend_2 || (rotation == Level0GridMap.Rotation.DEG_90 && wall_w && MapGenerator.has_flag(pw, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			
			lowend_1 = lowend_1 || (rotation == Level0GridMap.Rotation.DEG_0 && wall_w && MapGenerator.has_flag(pw, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_1 = lowend_1 || (rotation == Level0GridMap.Rotation.DEG_180 && wall_e && MapGenerator.has_flag(pe, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_1 = lowend_1 || (rotation == Level0GridMap.Rotation.DEG_270 && wall_n && MapGenerator.has_flag(pn, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_1 = lowend_1 || (rotation == Level0GridMap.Rotation.DEG_90 && wall_s && MapGenerator.has_flag(ps, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))

			lowend_3 = lowend_3 || (rotation == Level0GridMap.Rotation.DEG_0 && wall_e && MapGenerator.has_flag(pe, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_3 = lowend_3 || (rotation == Level0GridMap.Rotation.DEG_180 && wall_w && MapGenerator.has_flag(pw, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_3 = lowend_3 || (rotation == Level0GridMap.Rotation.DEG_270 && wall_s && MapGenerator.has_flag(ps, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))
			lowend_3 = lowend_3 || (rotation == Level0GridMap.Rotation.DEG_90 && wall_n && MapGenerator.has_flag(pn, MapGenerator.Pixel.FLAG_WALL_TOP_GAP))

			# combinations not supported yet. just prio
			if lowend_1:
				mesh_name = Level0GridMap.MESH_NAME_WALL_T_LOWEND1
			if lowend_2:
				mesh_name = Level0GridMap.MESH_NAME_WALL_T_LOWEND2
			if lowend_3:
				mesh_name = Level0GridMap.MESH_NAME_WALL_T_LOWEND3
			
		
		if mesh_name != "":
			_grid_map.add_tile(mesh_name, _center_index, rotation)
		
	#if (pixel & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_WALL:
		

func _load_section(section: MapGenerator.Section) -> void:
	var index: Vector2i = Vector2i(0,0)
	for local_y: int in range(0, section.h):
		index.y = local_y + section.y
		for local_x: int in range(0, section.w):
			index.x = local_x + section.x
			_map[index] = section.get_pixel(index.x, index.y)
	
	for local_y: int in range(0, section.h):
		index.y = local_y + section.y
		for local_x: int in range(0, section.w):
			index.x = local_x + section.x
			_load_tile(index, section.get_pixel(index.x, index.y), section)
	
