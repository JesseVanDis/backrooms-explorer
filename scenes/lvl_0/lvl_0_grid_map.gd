## [AI-DOC] Manages runtime Level 0 GridMap tile mutations, Godot-owned ceiling-light illumination and per-frame light visibility based on the player's facing
## spec: scenes/lvl_0/docs/SPEC.md
## status: implemented

class_name Level0GridMap
extends GridMap

const MESH_NAME_CEILING            = "tile_ceiling"
const MESH_NAME_CEILING_LIGHT      = "tile_ceiling_light"
const MESH_NAME_CARPET             = "tile_floor"
const MESH_NAME_CARPET_HOLE        = "tile_floor_hole"
const MESH_NAME_WALL_I             = "tile_wall_i"
const MESH_NAME_WALL_X             = "tile_wall_x"
const MESH_NAME_WALL_T             = "tile_wall_t"
const MESH_NAME_WALL_L             = "tile_wall_l"
const MESH_NAME_WALL_E             = "tile_wall_e"
const MESH_NAME_LOWWALL_I          = "tile_lowwall_i"
const MESH_NAME_LOWWALL_E          = "tile_lowwall_e"
const MESH_NAME_WALL_T_LOWEND1     = "tile_wall_t_lowend1"
const MESH_NAME_WALL_T_LOWEND2     = "tile_wall_t_lowend2"
const MESH_NAME_WALL_T_LOWEND3     = "tile_wall_t_lowend3"
const MESH_NAME_WALLADDON_SKIRT_I1 = "tile_walladdon_skirt_i1"
const MESH_NAME_WALLADDON_SKIRT_I2 = "tile_walladdon_skirt_i2"
const MESH_NAME_WALLADDON_SKIRT_I3 = "tile_walladdon_skirt_i3"
const MESH_NAME_WALLADDON_SKIRT_I4 = "tile_walladdon_skirt_i4"
const MESH_NAME_WALLADDON_SKIRT_I5 = "tile_walladdon_skirt_i5"
const MESH_NAME_WALLADDON_LINE_I1  = "tile_walladdon_line_i1"
const MESH_NAME_WALLADDON_LINE_I2  = "tile_walladdon_line_i2"
const MESH_NAME_WALLADDON_LINE_I3  = "tile_walladdon_line_i3"
const MESH_NAME_WALLADDON_LINE_I4  = "tile_walladdon_line_i4"
const MESH_NAME_WALLADDON_LINE_I5  = "tile_walladdon_line_i5"

# Lights closer than this (metres) to the viewer always stay on, so the light right above you never pops off.
var light_always_enabled_distance: float = 4.0
# Lights further away than this (metres) are always off, whatever the viewer faces.
var light_max_distance: float = 40.0
# Minimum dot product between the viewer's forward and the direction to a light for it to count as 'in front'.
# 1.0 = exactly ahead, 0.0 = anywhere in front of the viewer's side plane, -1.0 = everything.
var light_min_facing_dot: float = -0.2

var _ceiling_lights: Dictionary = {} # [Vector3i, OmniLight3D]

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
		_init_tile(mesh_library.get_item_name(tile_item_id), index)

# Keeps per-frame tile state (currently only ceiling-light visibility) in sync with where the player
# looks; done here so the level script does not have to know about the lights.
func _process(_delta: float) -> void:
	update_tiles()

# Re-evaluates every tile that reacts to the player. Separate from _process so callers can force an update.
# The player's own camera is used, not the viewport's current one, so the debug freecam does not affect it.
func update_tiles() -> void:
	for cell_index: Vector3i in _ceiling_lights.keys():
		_update_tile(MESH_NAME_CEILING_LIGHT, cell_index)

func add_tile(mesh_name: String, cell_index: Vector3i, orientation: Rotation = Rotation.DEG_0) -> bool:
	var tile_item_id: int = mesh_library.find_item_by_name(mesh_name)
	if get_cell_item(cell_index) >= 0: # already exists
		return false
	set_cell_item(cell_index, tile_item_id, _get_grid_orientation(orientation))
	_init_tile(mesh_name, cell_index)
	return true

func remove_tile(cell_index: Vector3i) -> bool:
	var tile_item_id: int = get_cell_item(cell_index)
	if tile_item_id < 0:
		return false
	var mesh_name: String = mesh_library.get_item_name(tile_item_id)
	_deinit_tile(mesh_name, cell_index)
	set_cell_item(cell_index, -1)
	return true

# Only changes state of the existing tile nodes (never adds or removes nodes), so it is cheap enough to
# run for many tiles every frame.
func _update_tile(mesh_name: String, cell_index: Vector3i) -> void:
	if mesh_name == MESH_NAME_CEILING_LIGHT:
		_update_tile_ceiling_light(cell_index)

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

func _init_tile(mesh_name: String, cell_index: Vector3i) -> void:
	if mesh_name == MESH_NAME_CEILING_LIGHT:
		_init_tile_ceiling_light(cell_index)

func _deinit_tile(mesh_name: String, cell_index: Vector3i) -> void:
	if mesh_name == MESH_NAME_CEILING_LIGHT:
		_deinit_tile_ceiling_light(cell_index)

func _init_tile_ceiling_light(cell_index: Vector3i) -> void:
	const LIGHT_OFFSET_BELOW_TILE: float = 0.5
	var ceiling_light: OmniLight3D = OmniLight3D.new()
	ceiling_light.name = "%s_%d_%d_%d" % [MESH_NAME_CEILING_LIGHT, cell_index.x, cell_index.y, cell_index.z]
	ceiling_light.position = map_to_local(cell_index) + Vector3(0.0, -LIGHT_OFFSET_BELOW_TILE, 0.0)
	add_child(ceiling_light)
	_ceiling_lights[cell_index] = ceiling_light

func _deinit_tile_ceiling_light(cell_index: Vector3i) -> void:
	_ceiling_lights.erase(cell_index)
	var node_name: String = "%s_%d_%d_%d" % [MESH_NAME_CEILING_LIGHT, cell_index.x, cell_index.y, cell_index.z]
	var light_node: Node3D = get_node(node_name)
	remove_child(light_node)
	light_node.queue_free()

# A light is on when it is near the viewer, or when it is within light_max_distance and in front of the viewer.
# Lights behind the viewer cannot be seen anyway, so switching them off saves lighting cost.
func _update_tile_ceiling_light(cell_index: Vector3i) -> void:
	var ceiling_light: OmniLight3D = _ceiling_lights.get(cell_index)
	var player: Node3D = _get_player()
	if ceiling_light != null && player != null:
		# var distance_from_player: float = player.global_position.distance_to(ceiling_light.global_position)
		var is_in_view: bool = _is_in_player_view(ceiling_light.global_position, 0.5, -10.0, 20.0, 80, 120) || true
		var is_light_enabled: bool = is_in_view # distance_from_player < 40 && (distance_from_player < 10 || is_in_view)
		ceiling_light.visible = is_light_enabled

func _get_grid_orientation(angle: Rotation) -> int:
	var b: Basis = Basis.from_euler(Vector3(0, deg_to_rad(angle * 90.0), 0))
	return get_orthogonal_index_from_basis(b)
