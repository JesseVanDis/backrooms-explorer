## [AI-DOC] Adds Godot-owned illumination beneath authored Level 0 ceiling-light GridMap tiles
## spec: scenes/lvl_0/docs/SPEC.md
## status: implemented

extends GridMap

const CEILING_LIGHT_ITEM_NAME: String = "ceiling_light"
const LIGHT_OFFSET_BELOW_TILE: float = 0.5

var _ceiling_lights_initialized: bool = false


# Keeps dynamic light children from being duplicated if this GridMap is asked to run ready again.
func _ready() -> void:
	if _ceiling_lights_initialized:
		return
	if not _add_ceiling_lights():
		return
	_ceiling_lights_initialized = true


# Adds real point lights without changing the imported ceiling-light mesh or its scene nodes.
func _add_ceiling_lights() -> bool:
	if mesh_library == null:
		push_error("Level 0 GridMap has no MeshLibrary for ceiling-light placement")
		return false

	var ceiling_light_item_id: int = mesh_library.find_item_by_name(CEILING_LIGHT_ITEM_NAME)
	if ceiling_light_item_id < 0:
		push_error("Level 0 MeshLibrary has no item named " + CEILING_LIGHT_ITEM_NAME)
		return false

	var ceiling_light_cells: Array[Vector3i] = get_used_cells_by_item(ceiling_light_item_id)
	for cell: Vector3i in ceiling_light_cells:
		var ceiling_light: OmniLight3D = OmniLight3D.new()
		ceiling_light.name = "CeilingLight_%d_%d_%d" % [cell.x, cell.y, cell.z]
		ceiling_light.position = map_to_local(cell) + Vector3(0.0, -LIGHT_OFFSET_BELOW_TILE, 0.0)
		add_child(ceiling_light)
	return true
