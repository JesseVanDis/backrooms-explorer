## [AI-DOC] Manages runtime Level 0 GridMap tile mutations and Godot-owned ceiling-light illumination
## spec: scenes/lvl_0/docs/SPEC.md
## status: implemented

extends GridMap

const MESH_NAME_CEILING_LIGHT = "ceiling_light"

# Adds lights for authored cells while preserving any lights created by tiles placed before _ready.
func _ready() -> void:
	for index: Vector3i in get_used_cells():
		var tile_item_id: int = get_cell_item(index)
		_init_tile(mesh_library.get_item_name(tile_item_id), index)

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


func add_tile(mesh_name: String, index_x: int, index_y: int, index_z: int) -> bool:
	var tile_item_id: int = mesh_library.find_item_by_name(mesh_name)
	var cell: Vector3i = Vector3i(index_x, index_y, index_z)
	if get_cell_item(cell) >= 0: # already exists
		return false
	set_cell_item(cell, tile_item_id)
	_init_tile(mesh_name, cell)
	return true

func remove_tile(index_x: int, index_y: int, index_z: int) -> bool:
	var cell: Vector3i = Vector3i(index_x, index_y, index_z)
	var tile_item_id: int = get_cell_item(cell)
	if tile_item_id < 0:
		return false
	var mesh_name: String = mesh_library.get_item_name(tile_item_id)
	_deinit_tile(mesh_name, cell)
	set_cell_item(cell, -1)
	return true
