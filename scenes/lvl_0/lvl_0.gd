## [AI-DOC] Level 0 root: turns MapGenerator pixels into GridMap tiles, streaming square chunks in and out around the player
## spec: docs/ai/systems/map_generation.md
## status: partial
## notes: chunks are generated off the main thread via MapGenerator.generate_map_async and only tiles are placed on the main thread

class_name Lvl_0
extends LevelRoot

# Radius (in tiles) around the player in which the map must exist.
const VIEW_DISTANCE: int = 100
# Edge length (in tiles) of one chunk.
const CHUNK_SIZE: int = 32
# Extra distance past VIEW_DISTANCE before a chunk is removed again, so walking back and forth over a
# chunk border does not load and unload the same chunk every step.
const UNLOAD_MARGIN: int = CHUNK_SIZE
# Amount of chunks that may be generating at the same time.
const MAX_CONCURRENT_GENERATIONS: int = 2
# A chunk is generated with a ring of this many extra tiles, only used as wall-neighbour lookup so
# walls on a chunk border pick the right mesh even when the neighbouring chunk is not loaded yet.
const CHUNK_PADDING: int = 1

@onready var _grid_map: Level0GridMap = $_viewport_container/_viewport/GridMap
var _map_generator: MapGenerator = MapGenerator.new()
var _did_hit_floor: bool = false
var _map: Dictionary = {} # [Vector2i, Pixel]
var _loaded_chunks: Dictionary = {} # [Vector2i, bool]
var _pending_chunks: Dictionary = {} # [Vector2i, Promise]
var _last_player_chunk: Vector2i = Vector2i.ZERO
var _has_last_player_chunk: bool = false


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
	
	# The chunk below the player is generated synchronously, so the player never falls into the void.
	# Everything else streams in asynchronously from _process.
	var spawn_chunk: Vector2i = _get_chunk_index_of_tile(Vector2i.ZERO)
	_load_chunk(spawn_chunk, _generate_chunk_section(spawn_chunk))

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:
	_handle_player_landing()
	_handle_chunk_streaming()

func _handle_player_landing() -> void:
	if _player:
		if !_did_hit_floor && _player.is_on_floor():
			_player.activate_behaviour("lvl_0_landing")
			_did_hit_floor = true

func _try_load_tile_wall_addon(pixel: MapGenerator.Pixel, tile_index: Vector2i, layer: int, mesh_name_start: String, wall_flag: MapGenerator.Pixel, variant: int) -> int:
	if MapGenerator.has_flag(pixel, wall_flag):
		_grid_map.add_tile(mesh_name_start + str(layer + variant), Vector3i(tile_index.x, -(layer+variant), tile_index.y), Level0GridMap.Rotation.DEG_0)
		return layer + 1
	return layer


# Exposes the complete map-generator pixel bitmask to diagnose Level 0 tile interpretation.
func _load_tile(tile_index: Vector2i, pixel: MapGenerator.Pixel, _section: MapGenerator.Section) -> void:
	# print("pixel: 0x%016X" % pixel)
	var ceiling_index:       Vector3i = Vector3i(tile_index.x, 1, tile_index.y)
	var _center_index:       Vector3i = Vector3i(tile_index.x, 0, tile_index.y)
	var floor_index:         Vector3i = Vector3i(tile_index.x, -1, tile_index.y)
	var addon_skirt_index:   Vector3i = Vector3i(tile_index.x, -2, tile_index.y)
	var addon_line_index:    Vector3i = Vector3i(tile_index.x, 2, tile_index.y)
	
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
		
		# alias
		var wses: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_SKIRT_FE_S
		var wsen: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_SKIRT_FE_N
		var wsws: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_SKIRT_FW_S
		var wswn: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_SKIRT_FW_N
		var wsne: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_SKIRT_FN_E
		var wsnw: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_SKIRT_FN_W
		var wsse: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_SKIRT_FS_E
		var wssw: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_SKIRT_FS_W

		var wles: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_LINE_FE_S
		var wlen: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_LINE_FE_N
		var wlws: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_LINE_FW_S
		var wlwn: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_LINE_FW_N
		var wlne: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_LINE_FN_E
		var wlnw: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_LINE_FN_W
		var wlse: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_LINE_FS_E
		var wlsw: MapGenerator.Pixel = MapGenerator.Pixel.FLAG_WALL_LINE_FS_W
		
		# wall deco		
		_try_load_tile_wall_addon(pixel, tile_index, 2, Level0GridMap.MESH_NAME_WALLADDON_SKIRT_LX, MapGenerator.Pixel.FLAG_WALL_SKIRT_FS_E, 0)
		_try_load_tile_wall_addon(pixel, tile_index, 2, Level0GridMap.MESH_NAME_WALLADDON_SKIRT_LX, MapGenerator.Pixel.FLAG_WALL_SKIRT_FS_W, 4)
		_try_load_tile_wall_addon(pixel, tile_index, 2, Level0GridMap.MESH_NAME_WALLADDON_SKIRT_LX, MapGenerator.Pixel.FLAG_WALL_SKIRT_FN_W, 2)
		_try_load_tile_wall_addon(pixel, tile_index, 2, Level0GridMap.MESH_NAME_WALLADDON_SKIRT_LX, MapGenerator.Pixel.FLAG_WALL_SKIRT_FN_E, 6)
		_try_load_tile_wall_addon(pixel, tile_index, 2, Level0GridMap.MESH_NAME_WALLADDON_SKIRT_LX, MapGenerator.Pixel.FLAG_WALL_SKIRT_FE_N, 1)
		_try_load_tile_wall_addon(pixel, tile_index, 2, Level0GridMap.MESH_NAME_WALLADDON_SKIRT_LX, MapGenerator.Pixel.FLAG_WALL_SKIRT_FE_S, 5)
		_try_load_tile_wall_addon(pixel, tile_index, 2, Level0GridMap.MESH_NAME_WALLADDON_SKIRT_LX, MapGenerator.Pixel.FLAG_WALL_SKIRT_FW_S, 3)
		_try_load_tile_wall_addon(pixel, tile_index, 2, Level0GridMap.MESH_NAME_WALLADDON_SKIRT_LX, MapGenerator.Pixel.FLAG_WALL_SKIRT_FW_N, 7)
		
			
		#
		## if (pixel & skirt_mask) == flag     0x000000FF000000
		#
		##if 	MapGenerator.has_flag(pixel, wses | wsen | wsws | wswn) || MapGenerator.has_flag(pixel, wsne | wsnw | wsse | wssw): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I1; r = rotation			
		##elif MapGenerator.has_flag(pixel, wses | wsen): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I2; r = Level0GridMap.Rotation.DEG_270
		##elif MapGenerator.has_flag(pixel, wsws | wswn): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I2; r = Level0GridMap.Rotation.DEG_90
		##elif MapGenerator.has_flag(pixel, wsne | wsnw): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I2; r = Level0GridMap.Rotation.DEG_0
		##elif MapGenerator.has_flag(pixel, wsse | wssw): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I2; r = Level0GridMap.Rotation.DEG_180
		##elif MapGenerator.has_flag(pixel, wsse | wsne): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I3; r = Level0GridMap.Rotation.DEG_0
		##elif MapGenerator.has_flag(pixel, wssw | wsnw): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I3; r = Level0GridMap.Rotation.DEG_180
		##elif MapGenerator.has_flag(pixel, wswn | wsen): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I3; r = Level0GridMap.Rotation.DEG_90
		##elif MapGenerator.has_flag(pixel, wsws | wses): m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I3; r = Level0GridMap.Rotation.DEG_270
		##elif MapGenerator.has_flag(pixel, wsse):        m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I5; r = Level0GridMap.Rotation.DEG_0
		##elif MapGenerator.has_flag(pixel, wssw):        m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I4; r = Level0GridMap.Rotation.DEG_180
		##elif MapGenerator.has_flag(pixel, wsne):        m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I4; r = Level0GridMap.Rotation.DEG_0
		##elif MapGenerator.has_flag(pixel, wsnw):        m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I5; r = Level0GridMap.Rotation.DEG_180
		##elif MapGenerator.has_flag(pixel, wsen):        m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I5; r = Level0GridMap.Rotation.DEG_90
		##elif MapGenerator.has_flag(pixel, wses):        m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I4; r = Level0GridMap.Rotation.DEG_270
		##elif MapGenerator.has_flag(pixel, wswn):        m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I4; r = Level0GridMap.Rotation.DEG_90
		##elif MapGenerator.has_flag(pixel, wsws):        m = Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I5; r = Level0GridMap.Rotation.DEG_270
		#skirt_mesh = m
		#skirt_rotation = r
		#
		## pixel & 0x000000FF000000 == flag     0x000000FF000000
		#r = Level0GridMap.Rotation.DEG_0
		#m = ""
		##if 	MapGenerator.has_flag(pixel, wles | wlen | wlws | wlwn) || MapGenerator.has_flag(pixel, wlne | wlnw | wlse | wlsw): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I1; r = rotation
		##elif MapGenerator.has_flag(pixel, wles | wlen): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I2; r = Level0GridMap.Rotation.DEG_270
		##elif MapGenerator.has_flag(pixel, wlws | wlwn): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I2; r = Level0GridMap.Rotation.DEG_90
		##elif MapGenerator.has_flag(pixel, wlne | wlnw): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I2; r = Level0GridMap.Rotation.DEG_0
		##elif MapGenerator.has_flag(pixel, wlse | wlsw): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I2; r = Level0GridMap.Rotation.DEG_180
		##elif MapGenerator.has_flag(pixel, wlse | wlne): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I3; r = Level0GridMap.Rotation.DEG_0
		##elif MapGenerator.has_flag(pixel, wlsw | wlnw): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I3; r = Level0GridMap.Rotation.DEG_180
		##elif MapGenerator.has_flag(pixel, wlwn | wlen): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I3; r = Level0GridMap.Rotation.DEG_90
		##elif MapGenerator.has_flag(pixel, wlws | wles): m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I3; r = Level0GridMap.Rotation.DEG_270
		##elif MapGenerator.has_flag(pixel, wlse):        m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I5; r = Level0GridMap.Rotation.DEG_0
		##elif MapGenerator.has_flag(pixel, wlsw):        m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I4; r = Level0GridMap.Rotation.DEG_180
		##elif MapGenerator.has_flag(pixel, wlne):        m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I4; r = Level0GridMap.Rotation.DEG_0
		##elif MapGenerator.has_flag(pixel, wlnw):        m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I5; r = Level0GridMap.Rotation.DEG_180
		##elif MapGenerator.has_flag(pixel, wlen):        m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I5; r = Level0GridMap.Rotation.DEG_90
		##elif MapGenerator.has_flag(pixel, wles):        m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I4; r = Level0GridMap.Rotation.DEG_270
		##elif MapGenerator.has_flag(pixel, wlwn):        m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I4; r = Level0GridMap.Rotation.DEG_90
		##elif MapGenerator.has_flag(pixel, wlws):        m = Level0GridMap.MESH_NAME_WALLADDON_LINE_I5; r = Level0GridMap.Rotation.DEG_270
		#line_mesh = m
		#line_rotation = r
		#
		#if skirt_mesh != "":
			#_grid_map.add_tile(skirt_mesh, addon_skirt_index, skirt_rotation)
		#if line_mesh != "":
			#_grid_map.add_tile(line_mesh, addon_line_index, line_rotation)
	
			#_grid_map.add_tile(Level0GridMap.MESH_NAME_WALLADDON_SKIRT_I1, addon_skirt_index, rotation)
			#_grid_map.add_tile(Level0GridMap.MESH_NAME_WALLADDON_LINE_I1, addon_line_index, rotation)
		
		
		if mesh_name != "":
			_grid_map.add_tile(mesh_name, _center_index, rotation)
		
	#if (pixel & MapGenerator.TILE_MASK) == MapGenerator.Pixel.TILE_WALL:
		

# Returns the chunk that contains a tile, using floor so negative coordinates land in the right chunk.
func _get_chunk_index_of_tile(tile_index: Vector2i) -> Vector2i:
	return Vector2i(floori(float(tile_index.x) / float(CHUNK_SIZE)), floori(float(tile_index.y) / float(CHUNK_SIZE)))

# Wall meshes depend on neighbouring pixels, so the distance is measured to the closest point of the
# chunk instead of its centre; otherwise a chunk could be half in view and still count as far away.
func _get_distance_to_chunk(chunk_index: Vector2i, player_position: Vector2) -> float:
	var chunk_min: Vector2 = Vector2(chunk_index * CHUNK_SIZE)
	var chunk_max: Vector2 = chunk_min + Vector2(CHUNK_SIZE, CHUNK_SIZE)
	return player_position.distance_to(player_position.clamp(chunk_min, chunk_max))

# Player position on the tile grid (x/z of the grid map), since the map y axis is the world z axis.
func _get_player_tile_position() -> Vector2:
	var local_position: Vector3 = _grid_map.to_local(_player.global_position)
	return Vector2(local_position.x, local_position.z)

# Synchronous generation of a chunk including its padding ring, only used for the spawn chunk.
func _generate_chunk_section(chunk_index: Vector2i) -> MapGenerator.Section:
	var start: Vector2i = chunk_index * CHUNK_SIZE - Vector2i(CHUNK_PADDING, CHUNK_PADDING)
	var end: Vector2i = start + Vector2i(CHUNK_SIZE + 2 * CHUNK_PADDING, CHUNK_SIZE + 2 * CHUNK_PADDING)
	return _map_generator.generate_map(start.x, start.y, end.x, end.y)

# Runs every frame but only does work when the player entered another chunk, as scanning the
# surrounding chunks every frame would be wasted effort. Finished generations call _update_chunks
# themselves.
func _handle_chunk_streaming() -> void:
	if !_player:
		return
	var player_tile: Vector2 = _get_player_tile_position()
	var player_chunk: Vector2i = _get_chunk_index_of_tile(Vector2i(floori(player_tile.x), floori(player_tile.y)))
	if _has_last_player_chunk && player_chunk == _last_player_chunk:
		return
	_last_player_chunk = player_chunk
	_has_last_player_chunk = true
	_update_chunks()

# Starts generating the missing chunks inside VIEW_DISTANCE (nearest first, so the player's surroundings
# arrive before the horizon) and removes chunks that are further away than VIEW_DISTANCE + UNLOAD_MARGIN.
func _update_chunks() -> void:
	var player_position: Vector2 = _get_player_tile_position()
	var player_chunk: Vector2i = _get_chunk_index_of_tile(Vector2i(floori(player_position.x), floori(player_position.y)))
	var chunk_radius: int = ceili(float(VIEW_DISTANCE) / float(CHUNK_SIZE))
	
	var wanted_chunks: Array[Vector2i] = []
	for chunk_y: int in range(player_chunk.y - chunk_radius, player_chunk.y + chunk_radius + 1):
		for chunk_x: int in range(player_chunk.x - chunk_radius, player_chunk.x + chunk_radius + 1):
			var chunk_index: Vector2i = Vector2i(chunk_x, chunk_y)
			if _get_distance_to_chunk(chunk_index, player_position) > float(VIEW_DISTANCE):
				continue
			if _loaded_chunks.has(chunk_index) || _pending_chunks.has(chunk_index):
				continue
			wanted_chunks.append(chunk_index)
	wanted_chunks.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _get_distance_to_chunk(a, player_position) < _get_distance_to_chunk(b, player_position))
	
	for chunk_index: Vector2i in wanted_chunks:
		if _pending_chunks.size() >= MAX_CONCURRENT_GENERATIONS:
			break
		_start_chunk_generation(chunk_index)
	
	var chunks_to_unload: Array[Vector2i] = []
	for chunk_index: Vector2i in _loaded_chunks.keys():
		if _get_distance_to_chunk(chunk_index, player_position) > float(VIEW_DISTANCE + UNLOAD_MARGIN):
			chunks_to_unload.append(chunk_index)
	for chunk_index: Vector2i in chunks_to_unload:
		_unload_chunk(chunk_index)

# generate_map_async keeps the heavy generation off the main thread, which is what prevents stutter
# while walking; only the (cheap) tile placement happens in the callback on the main thread.
func _start_chunk_generation(chunk_index: Vector2i) -> void:
	var start: Vector2i = chunk_index * CHUNK_SIZE - Vector2i(CHUNK_PADDING, CHUNK_PADDING)
	var end: Vector2i = start + Vector2i(CHUNK_SIZE + 2 * CHUNK_PADDING, CHUNK_SIZE + 2 * CHUNK_PADDING)
	var promise: Promise = _map_generator.generate_map_async(start.x, start.y, end.x, end.y)
	_pending_chunks[chunk_index] = promise
	promise.and_then(func(section: MapGenerator.Section) -> void:
		_on_chunk_generated(chunk_index, section)
	).catch(func(reason: Variant) -> void:
		push_error("Generating chunk %s failed: %s" % [chunk_index, reason])
		_pending_chunks.erase(chunk_index)
	)

# The player may have walked away while the chunk was generating; such a chunk is dropped instead of
# placed, as it would only be removed again right away.
func _on_chunk_generated(chunk_index: Vector2i, section: MapGenerator.Section) -> void:
	_pending_chunks.erase(chunk_index)
	if section == null:
		push_error("Chunk %s was generated without a section" % [chunk_index])
		return
	if _player && _get_distance_to_chunk(chunk_index, _get_player_tile_position()) <= float(VIEW_DISTANCE + UNLOAD_MARGIN):
		_load_chunk(chunk_index, section)
	# a generation slot became free, so the next missing chunk can start
	_update_chunks()

# Places the tiles of the chunk itself; the padding ring of the section is only stored for neighbour lookups.
func _load_chunk(chunk_index: Vector2i, section: MapGenerator.Section) -> void:
	if _loaded_chunks.has(chunk_index):
		return
	_loaded_chunks[chunk_index] = true
	_load_section(section, Rect2i(chunk_index * CHUNK_SIZE, Vector2i(CHUNK_SIZE, CHUNK_SIZE)))

# Removes every tile of the chunk (floor, centre and ceiling cell) so memory and node count stay bounded
# no matter how far the player walks.
func _unload_chunk(chunk_index: Vector2i) -> void:
	_loaded_chunks.erase(chunk_index)
	var chunk_start: Vector2i = chunk_index * CHUNK_SIZE
	for local_y: int in range(0, CHUNK_SIZE):
		for local_x: int in range(0, CHUNK_SIZE):
			var tile_index: Vector2i = chunk_start + Vector2i(local_x, local_y)
			_grid_map.remove_tile(Vector3i(tile_index.x, 1, tile_index.y))
			_grid_map.remove_tile(Vector3i(tile_index.x, 0, tile_index.y))
			_grid_map.remove_tile(Vector3i(tile_index.x, -1, tile_index.y))
			_map.erase(tile_index)

# Only tiles inside tile_rect are placed. The whole section is still stored in _map first, because
# _load_tile looks at the neighbours of a tile, which for border tiles lie in the padding ring.
func _load_section(section: MapGenerator.Section, tile_rect: Rect2i) -> void:
	var index: Vector2i = Vector2i(0,0)
	for local_y: int in range(0, section.h):
		index.y = local_y + section.y
		for local_x: int in range(0, section.w):
			index.x = local_x + section.x
			_map[index] = section.get_pixel(index.x, index.y)
	
	for tile_y: int in range(tile_rect.position.y, tile_rect.end.y):
		for tile_x: int in range(tile_rect.position.x, tile_rect.end.x):
			_load_tile(Vector2i(tile_x, tile_y), section.get_pixel(tile_x, tile_y), section)
