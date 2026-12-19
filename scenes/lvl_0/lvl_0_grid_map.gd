## [AI-DOC] Manages runtime Level 0 GridMap tile mutations and Godot-owned ceiling-light illumination
## spec: scenes/lvl_0/docs/SPEC.md
## status: implemented

class_name Level0GridMap
extends GridMap

const MESH_NAME_CEILING          = "tile_ceiling"
const MESH_NAME_CEILING_LIGHT    = "tile_ceiling_light"
const MESH_NAME_CARPET           = "tile_floor"
const MESH_NAME_CARPET_HOLE      = "tile_floor_hole"
const MESH_NAME_WALL_I           = "tile_wall_i"
const MESH_NAME_WALL_X           = "tile_wall_x"
const MESH_NAME_WALL_T           = "tile_wall_t"
const MESH_NAME_WALL_L           = "tile_wall_l"
const MESH_NAME_WALL_E           = "tile_wall_e"
const MESH_NAME_LOWWALL_I        = "tile_lowwall_i"
const MESH_NAME_LOWWALL_E        = "tile_lowwall_e"
const MESH_NAME_WALL_T_LOWEND1   = "tile_wall_t_lowend1"
const MESH_NAME_WALL_T_LOWEND2   = "tile_wall_t_lowend2"
const MESH_NAME_WALL_T_LOWEND3   = "tile_wall_t_lowend3"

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

func _deinit_tile_ceiling_light(cell_index: Vector3i) -> void:
	var node_name: String = "%s_%d_%d_%d" % [MESH_NAME_CEILING_LIGHT, cell_index.x, cell_index.y, cell_index.z]
	var light_node: Node3D = get_node(node_name)
	remove_child(light_node)
	light_node.queue_free()

func _get_grid_orientation(angle: Rotation) -> int:
	var b: Basis = Basis.from_euler(Vector3(0, deg_to_rad(angle * 90.0), 0))
	return get_orthogonal_index_from_basis(b)
