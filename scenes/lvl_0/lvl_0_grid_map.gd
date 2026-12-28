## [AI-DOC] Manages runtime Level 0 GridMap tile mutations, Godot-owned ceiling-light illumination and per-frame light visibility based on the player's facing
## spec: scenes/lvl_0/docs/SPEC.md
## status: implemented

class_name Level0GridMap
extends GridMap

const MESH_NAME_CEILING                 = "tile_ceiling"
const MESH_NAME_CEILING_LIGHT           = "tile_ceiling_light"
const MESH_NAME_CEILING_LIGHT_OFF       = "tile_ceiling_light_off"
const MESH_NAME_CEILING_LIGHT_BLINK     = "tile_ceiling_light_blinking"
const MESH_NAME_CARPET                  = "tile_floor"
const MESH_NAME_CARPET_HOLE             = "tile_floor_hole"
const MESH_NAME_WALL_I                  = "tile_wall_i"
const MESH_NAME_WALL_X                  = "tile_wall_x"
const MESH_NAME_WALL_T                  = "tile_wall_t"
const MESH_NAME_WALL_L                  = "tile_wall_l"
const MESH_NAME_WALL_E                  = "tile_wall_e"
const MESH_NAME_LOWWALL_I               = "tile_lowwall_i"
const MESH_NAME_LOWWALL_E               = "tile_lowwall_e"
const MESH_NAME_WALL_T_LOWEND1          = "tile_wall_t_lowend1"
const MESH_NAME_WALL_T_LOWEND2          = "tile_wall_t_lowend2"
const MESH_NAME_WALL_T_LOWEND3          = "tile_wall_t_lowend3"
const MESH_NAME_WALLADDON_SKIRT_LX      = "tile_walladdon_skirt_l"
const MESH_NAME_WALLADDON_LINE_LX       = "tile_walladdon_line_l"
const MESH_NAME_ARCH_I                  = "tile_arch_i"
const MESH_NAME_ARCH_E                  = "tile_arch_e"

# Lights closer than this (metres) to the viewer always stay on, so the light right above you never pops off.
var light_always_enabled_distance: float = 4.0
# Lights further away than this (metres) are always off, whatever the viewer faces.
var light_max_distance: float = 40.0
# Minimum dot product between the viewer's forward and the direction to a light for it to count as 'in front'.
# 1.0 = exactly ahead, 0.0 = anywhere in front of the viewer's side plane, -1.0 = everything.
var light_min_facing_dot: float = -0.2

var _objects: Dictionary = {} # [Vector3i, TileObject]

# Base for everything that is spawned next to a tile (lights, ...). Exists so the grid map can create, update
# and remove all kinds of tile objects through one interface without knowing their concrete type.
class TileObject:
	var source: Level0GridMap
	var tile_index: Vector3i
	var tile_global_pos: Vector3
	var orientation: Rotation

	func _init(a_source: Level0GridMap, a_tile_index: Vector3i, a_orientation: Rotation) -> void:
		source = a_source
		tile_index = a_tile_index
		orientation = a_orientation
		tile_global_pos = source.to_global(source.map_to_local(tile_index)) # note: returns the center of the cell, not the corner.

	# Frees the nodes this object added to the grid map; must be overridden by objects that own nodes.
	func destroy() -> void:
		pass

	# Per-frame hook for objects that react to the player; most objects do nothing here.
	func update(_dt: float) -> void:
		pass
	
	

enum Rotation {
	DEG_0,
	DEG_90,
	DEG_180,
	DEG_270
}

	
# Adds lights for authored cells while preserving any lights created by tiles placed before _ready.
func _ready() -> void:
	for index: Vector3i in get_used_cells():
		var tile_item_id: int = get_cell_item(index)
		_init_tile(mesh_library.get_item_name(tile_item_id), index, Rotation.DEG_0)

# Keeps per-frame tile state (currently only ceiling-light visibility) in sync with where the player
# looks; done here so the level script does not have to know about the lights.
func _process(delta: float) -> void:
	update_tiles(delta)

# Re-evaluates every tile that reacts to the player. Separate from _process so callers can force an update.
# The player's own camera is used, not the viewport's current one, so the debug freecam does not affect it.
func update_tiles(dt: float) -> void:
	for tile_object: TileObject in _objects.values():
		tile_object.update(dt)

func add_tile(mesh_name: String, cell_index: Vector3i, orientation: Rotation = Rotation.DEG_0) -> bool:
	if _objects.get(cell_index) != null: # already exists
		return false
	if get_cell_item(cell_index) >= 0: # already exists
		return false
	
	var tile_obj: TileObject = _init_tile(mesh_name, cell_index, orientation)
	if tile_obj == null:
		var tile_item_id: int = mesh_library.find_item_by_name(mesh_name)
		set_cell_item(cell_index, tile_item_id, _get_grid_orientation(orientation))
	else:
		if get_cell_item(cell_index) == -1:
			# fallback if no tile was added
			var tile_item_id: int = mesh_library.find_item_by_name(mesh_name)
			set_cell_item(cell_index, tile_item_id, _get_grid_orientation(orientation))
		
	return true

func remove_tile(cell_index: Vector3i) -> bool:
	var tile_item_id: int = get_cell_item(cell_index)
	if tile_item_id < 0:
		return false
	_deinit_tile(cell_index)
	set_cell_item(cell_index, -1)
	return true

var _player: Player = null
var _player_camera: Camera3D = null
func _get_player() -> Player:
	if not _player:
		var level_root: LevelRoot = get_node("/root/root") as LevelRoot
		_player = level_root.player
	return _player
	
# Looked up lazily and cached, because the player is not necessarily in the tree yet when this node is ready.
# tolerance of 0.85 is about 30 degrees. 0.0 = 180deg
# aligned_width: anything inside a straight corridor of this width (metres, measured on the floor plane) counts
# as in view, even when the cone check would reject it. The corridors run along the n/s/w/e axes, only the two
# closest to the player's facing direction are used (e.g. facing north-east checks north and east).
# 0.0 disables the corridors.
# max_distance_aligned_width: how far (metres, along the axis) a corridor reaches.
# max_distance_fov: how far away (metres, straight line) the cone check still counts a position as in view.
func _is_in_player_view(pos: Vector3, tolerance: float = 0.5, forward_offset: float = -10.0, aligned_width: float = 10.0, max_distance_fov: float = 10.0, max_distance_aligned_width: float = 100.0) -> bool:
	# return true
	if _player_camera == null:
		_player_camera = UtilsNode.find_camera_recursive(_get_player())
	if _player_camera == null:
		return false
	var forward: Vector3 = -_player_camera.global_basis.z
	

	var forward_flat: Vector2 = Vector2(forward.x, forward.z)
	if aligned_width > 0.0 && forward_flat.length_squared() > 0.0001: # looking straight up/down has no floor direction
		forward_flat = forward_flat.normalized()
		var forward_flat_3d: Vector3 = Vector3(forward_flat.x, 0.0, forward_flat.y)
		
		const n: Vector2 = Vector2(0,1)
		const s: Vector2 = Vector2(0,-1)
		const w: Vector2 = Vector2(-1,0)
		const e: Vector2 = Vector2(1,0)
		
		# The two axes closest to where the player looks are the two with a positive dot product with the facing
		# direction: one per floor axis, so the sign of each facing component picks it. The corridors follow these
		# axes, not the facing direction itself, so they stay lined up with the (grid aligned) map.
		var aligned_directions: Array[Vector2] = [
			e if forward_flat.x >= 0.0 else w,
			n if forward_flat.y >= 0.0 else s
		]
		
		var to_node_flat: Vector2 = Vector2(pos.x - _player_camera.global_position.x, pos.z - _player_camera.global_position.z)
		for aligned_direction: Vector2 in aligned_directions:
			var distance_along: float = to_node_flat.dot(aligned_direction)
			var distance_across: float = absf(to_node_flat.cross(aligned_direction))
			if distance_along > 0.0 && distance_along <= max_distance_aligned_width && distance_across <= aligned_width * 0.5:
				return true
	
		if _player_camera.global_position.distance_to(pos) > max_distance_fov:
			return false

		var to_node: Vector3 = (pos - _player_camera.global_position - (forward_flat_3d * forward_offset)).normalized()
		var dot: float = forward_flat_3d.dot(to_node)
		return dot > tolerance
		
	return false

# Creates the object a tile needs (if any) and registers it, so it gets updated and later removed with the tile.
# Any object already registered for the cell is destroyed first so re-initialising never leaks nodes.
func _init_tile(mesh_name: String, cell_index: Vector3i, orientation: Rotation) -> TileObject:
	_deinit_tile(cell_index)
	var obj: TileObject = null
	
	if mesh_name == MESH_NAME_CEILING_LIGHT:		obj = TileCeilingLight.new(self, cell_index, orientation)
	if mesh_name == MESH_NAME_CEILING_LIGHT_BLINK:	obj = TileCeilingLightBlinking.new(self, cell_index, orientation)
	if mesh_name == MESH_NAME_CARPET_HOLE:			obj = TileFloorHole.new(self, cell_index, orientation)
	
	if obj != null:
		_objects[cell_index] = obj
	return obj

# Destroys and unregisters the object of a cell; cells without an object are fine, hence no push_error.
func _deinit_tile(cell_index: Vector3i) -> void:
	var tile_object: TileObject = _objects.get(cell_index)
	if tile_object == null: # no push_error(...) intended
		return
	tile_object.destroy()
	_objects.erase(cell_index)

func _get_grid_orientation(angle: Rotation) -> int:
	var b: Basis = Basis.from_euler(Vector3(0, deg_to_rad(angle * 90.0), 0))
	return get_orthogonal_index_from_basis(b)
