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
SOURCE_PATTERN: re.Pattern = re.compile(r"^(?P<base>.+)_l(?P<layer>\d+)\.blend$")
LEVEL_HEIGHT_METERS: float = 2.8
ROTATIONS_DEGREES: tuple = (0, 90, 180, 270)
FLIP_OPTIONS: tuple = (False, True)

# ============================================================
# EXPORT FUNCTIONS
# ============================================================

# Builds the file name so a variant is identifiable by level, rotation and flip. The level number
# replaces the "_l<layer>" of the source name; the variant's height is (level - source layer) *
# LEVEL_HEIGHT_METERS above the authored model, which is already placed at its own layer.
def build_export_filename(base_name: str, level: int, rotation_degrees: int, is_flipped: bool) -> str:
    flipped_postfix: str = "_flipped" if is_flipped else ""
    return f"{base_name}_l{level}_{rotation_degrees}deg{flipped_postfix}.gltf"


# Joins duplicates of all meshes of the opened scene into one object, so a tile made from several
# meshes is transformed and exported as a single model. Returns the name of the joined object.
# The originals are left untouched, so the next variant starts from the authored state.
def create_joined_copy() -> str:
    originals: list = [obj for obj in bpy.context.scene.objects if obj.type == 'MESH' and obj.data is not None]
    if not originals:
        raise ValueError("Scene contains no mesh objects.")

    duplicate_names: list = []
    for original in originals:
        duplicate = original.copy()
        duplicate.data = original.data.copy()
        bpy.context.scene.collection.objects.link(duplicate)
        duplicate_names.append(duplicate.name)

    bpy.ops.object.select_all(action='DESELECT')
    for name in duplicate_names:
        bpy.data.objects[name].select_set(True)
    bpy.context.view_layer.objects.active = bpy.data.objects[duplicate_names[0]]
    # Blender refuses to join a single object, and there is nothing to join in that case.
    if len(duplicate_names) > 1 and 'FINISHED' not in bpy.ops.object.join():
        raise RuntimeError("Blender could not join the meshes.")

    joined = bpy.context.view_layer.objects.active
    if joined is None or joined.type != 'MESH':
        raise RuntimeError("Joined result is not a mesh.")
    # Bake the authored transforms in, so the variant transform below is relative to world origin.
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return joined.name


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
        object_name = create_joined_copy()
        height_meters: float = (level - source_layer) * LEVEL_HEIGHT_METERS
        apply_variant_transform(object_name, rotation_degrees, is_flipped, height_meters)

        filepath: str = os.path.join(EXPORT_DIR, build_export_filename(base_name, level, rotation_degrees, is_flipped))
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
    level: int = source_layer
    for is_flipped in FLIP_OPTIONS:
        for rotation_degrees in ROTATIONS_DEGREES:
            export_variant(base_name, level, source_layer, rotation_degrees, is_flipped)
            level += 1

print("All exports completed.")
