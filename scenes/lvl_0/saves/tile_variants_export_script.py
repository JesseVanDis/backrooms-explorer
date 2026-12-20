import bpy
import math
import os
import re

# ============================================================
# CONFIGURATION
# ============================================================

SOURCE_DIR: str = os.environ.get("SOURCE_DIR", ".")
EXPORT_DIR: str = os.environ.get("EXPORT_DIR", "./generated_tiles")
os.makedirs(EXPORT_DIR, exist_ok=True)

# Source files are named <name>_l<layer>.blend, where <layer> is the height layer the model sits at.
SOURCE_PATTERN: re.Pattern = re.compile(r"^(?P<base>.+)_l(?P<layer>-?\d+)\.blend$")
LEVEL_HEIGHT_METERS: float = 2.8
ROTATIONS_DEGREES: tuple = (0, 90, 180, 270)
FLIP_OPTIONS: tuple = (False, True)

# ============================================================
# EXPORT FUNCTIONS
# ============================================================

# Builds the file name from the level only. Every variant has its own level and therefore its own
# height, so rotation and flip do not need to be in the name. The level number replaces the
# "_l<layer>" of the source name.
def build_export_filename(base_name: str, level: int) -> str:
    return f"{base_name}_l{level}.gltf"


# Returns the one mesh object of the opened scene. The source files must contain exactly one
# object with one mesh, so anything else is reported instead of silently exporting a partial tile.
def find_single_mesh_object() -> bpy.types.Object:
    objects: list = list(bpy.context.scene.objects)
    mesh_objects: list = [obj for obj in objects if obj.type == 'MESH' and obj.data is not None]
    if len(objects) != 1 or len(mesh_objects) != 1:
        raise ValueError(f"Expected exactly 1 object that is a mesh, found {len(objects)} objects ({len(mesh_objects)} meshes).")
    return mesh_objects[0]


# Creates a copy of the source object, named after the exported file so the object and mesh names
# in the glTF identify the model. The source is renamed out of the way while the copy exists,
# because the variant at the source's own layer would otherwise get a ".001" name. The copy's
# transform is baked so the variant transform is relative to the world origin. Returns the copy's name.
def create_named_copy(source: bpy.types.Object, export_name: str) -> str:
    source_object_name: str = source.name
    source_mesh_name: str = source.data.name
    source.name = "__source_object"
    source.data.name = "__source_mesh"
    try:
        duplicate = source.copy()
        duplicate.data = source.data.copy()
        duplicate.name = export_name
        duplicate.data.name = export_name
        bpy.context.scene.collection.objects.link(duplicate)
    finally:
        source.name = source_object_name
        source.data.name = source_mesh_name

    bpy.ops.object.select_all(action='DESELECT')
    duplicate.select_set(True)
    bpy.context.view_layer.objects.active = duplicate
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return duplicate.name


# Flips (mirror on X), rotates around Z and lifts the joined object, then bakes it into the mesh.
# Baking is needed so the exported glTF contains the final vertices; a negative scale is applied
# by Blender including the winding/normal correction.
def apply_variant_transform(object_name: str, rotation_degrees: int, is_flipped: bool, height_meters: float) -> None:
    joined = bpy.data.objects[object_name]
    bpy.ops.object.select_all(action='DESELECT')
    joined.select_set(True)
    bpy.context.view_layer.objects.active = joined

    joined.scale = (-1.0 if is_flipped else 1.0, 1.0, 1.0)
    joined.rotation_euler = (0.0, 0.0, math.radians(rotation_degrees))
    joined.location = (0.0, 0.0, height_meters)
    # Scale and rotation are baked first; the location stays an object property so the lift is
    # not rotated, and is baked afterwards.
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


# Exports one variant and always removes the temporary object, also when the export fails.
def export_variant(base_name: str, level: int, source_layer: int, rotation_degrees: int, is_flipped: bool) -> None:
    object_name: str = ""
    try:
        export_filename: str = build_export_filename(base_name, level)
        object_name = create_named_copy(find_single_mesh_object(), export_filename[:-len(".gltf")])
        height_meters: float = (level - source_layer) * LEVEL_HEIGHT_METERS
        apply_variant_transform(object_name, rotation_degrees, is_flipped, height_meters)

        filepath: str = os.path.join(EXPORT_DIR, export_filename)
        bpy.ops.object.select_all(action='DESELECT')
        joined = bpy.data.objects[object_name]
        joined.select_set(True)
        bpy.context.view_layer.objects.active = joined
        result = bpy.ops.export_scene.gltf(filepath=filepath, export_format='GLTF_SEPARATE', use_selection=True)
        if 'FINISHED' not in result:
            raise RuntimeError(f"Blender could not export '{filepath}'.")
        print(f"Exported: {filepath}")
    finally:
        temporary = bpy.data.objects.get(object_name) if object_name != "" else None
        if temporary is not None:
            bpy.data.objects.remove(temporary, do_unlink=True)


# ============================================================
# MAIN
# ============================================================

source_files: list = sorted(f for f in os.listdir(SOURCE_DIR) if SOURCE_PATTERN.match(f))
if not source_files:
    raise RuntimeError(f"No files matching '<name>_l<layer>.blend' found in '{SOURCE_DIR}'.")

for source_file in source_files:
    match = SOURCE_PATTERN.match(source_file)
    base_name: str = match.group("base")
    source_layer: int = int(match.group("layer"))
    bpy.ops.wm.open_mainfile(filepath=os.path.join(SOURCE_DIR, source_file))
    # Every variant gets its own level, so no two variants share a height: the authored layer
    # first, then 90, 180, 270, then the flipped versions of all four rotations (8 layers).
    # A negative source layer (e.g. "_l-2") sits below ground, so its variants go further down.
    layer_step: int = -1 if source_layer < 0 else 1
    level: int = source_layer
    for is_flipped in FLIP_OPTIONS:
        for rotation_degrees in ROTATIONS_DEGREES:
            export_variant(base_name, level, source_layer, rotation_degrees, is_flipped)
            level += layer_step

print("All exports completed.")
