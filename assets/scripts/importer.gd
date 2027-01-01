@tool
extends EditorScenePostImport

# Blender material name -> Godot material path; one line per material so adding one is a single-line edit.
const MATERIAL_PATHS: Dictionary[String, String] = {
	"_mat_lvl0_wallpaper":     "res://scenes/lvl_0/wallpaper.tres",
	"_mat_lvl0_carpet":        "res://scenes/lvl_0/carpet.tres",
	"_mat_lvl0_carpet_fur":    "res://scenes/lvl_0/carpet_fur.tres",
	"_mat_lvl0_carpet_hole":    "res://scenes/lvl_0/carpet_hole.tres",
	"_mat_lvl0_ceiling_tile":  "res://scenes/lvl_0/ceiling_tile.tres",
	"_mat_plaster_yellow":     "res://assets/materials/plaster_yellow.tres",
	"_mat_plaster_brown":      "res://assets/materials/plaster_brown.tres",
	"_mat_true_black":         "res://assets/materials/true_black.tres",
}

# Godot calls this after importing a scene; needed so the material swap happens on every reimport.
func _post_import(scene: Node) -> Node:
	_replace_materials(scene)
	return scene


# Imported .blend materials cannot reference project resources, so walk the tree and override them here.
func _replace_materials(node: Node) -> void:
	var mesh_instance: MeshInstance3D = node as MeshInstance3D
	if mesh_instance != null and mesh_instance.mesh != null:
		for i: int in range(mesh_instance.mesh.get_surface_count()):
			var material: Material = mesh_instance.mesh.surface_get_material(i)

			if material == null:
				continue
			
			if not MATERIAL_PATHS.has(material.resource_name):
				if material.resource_name.begins_with("_mat_"):
					push_error("importer: could not load material '%s' please add this to the 'MATERIAL_PATHS' const in importer.gd" % [material.resource_name])
				continue

			var replacement: Material = load(MATERIAL_PATHS[material.resource_name]) as Material
			if replacement == null:
				push_error("importer: could not load material '%s' for blender material '%s'" % [MATERIAL_PATHS[material.resource_name], material.resource_name])
				continue

			print("importer: changing blender material '%s' (node '%s', surface %d) to '%s'" % [material.resource_name, mesh_instance.name, i, MATERIAL_PATHS[material.resource_name]])
			mesh_instance.set_surface_override_material(i, replacement)

	for child: Node in node.get_children():
		_replace_materials(child)
