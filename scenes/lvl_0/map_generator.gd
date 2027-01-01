## [AI-DOC] Procedural backrooms map generator that builds tile sections through multiple passes of bitmask pixels describing biomes, walls, arches and lights
## spec: docs/ai/systems/map_generation.md
## status: partial
## notes: generate_map returns a Section for the level, generate_map_image renders a section for debugging

extends Node

class_name MapGenerator

const CHANCE_BLINKING_LIGHT = 0.004

const BIOME_MASK                 = 0x000000000000FF
const WALL_MASK                  = 0x0000000000FF00
const TILE_MASK                  = 0x00000000FFFF00
const FLAG_MASK                  = 0x00FFFFFF000000
const PROP_MASK                  = 0xFF000000000000

enum Pixel {
	NONE                         = 0x00000000000000,
	BIOME_MESS                   = 0x00000000000001,
	BIOME_ROOMS                  = 0x00000000000002,
	BIOME_ARCHES                 = 0x00000000000003,
	BIOME_PILLARS                = 0x00000000000004,
	BIOME_HOLES                  = 0x00000000000005,
	TILE_WALL                    = 0x00000000000100,
	TILE_ARCH                    = 0x00000000000200,
	TILE_EMPTY                   = 0x00000000010000,
	TILE_CEILING_LIGHT           = 0x00000000020000,
	TILE_CEILING_LIGHT_BLINKING  = 0x00000000030000,
	FLAG_FLOOR_HOLE              = 0x00000001000000,
	FLAG_FLOOR_ROT_90            = 0x00000002000000,
	FLAG_FLOOR_MIRROR            = 0x00000004000000,
	FLAG_WALL_SKIRT_FN_E         = 0x00000001000000, # skirt FacingNorth, on eastern 'lobe'
	FLAG_WALL_SKIRT_FS_E         = 0x00000002000000,
	FLAG_WALL_SKIRT_FN_W         = 0x00000004000000,
	FLAG_WALL_SKIRT_FS_W         = 0x00000008000000,
	FLAG_WALL_SKIRT_FE_N         = 0x00000010000000,
	FLAG_WALL_SKIRT_FW_N         = 0x00000020000000,
	FLAG_WALL_SKIRT_FE_S         = 0x00000040000000,
	FLAG_WALL_SKIRT_FW_S         = 0x00000080000000,
	FLAG_WALL_LINE_FN_E          = 0x00000100000000,
	FLAG_WALL_LINE_FS_E          = 0x00000200000000,
	FLAG_WALL_LINE_FN_W          = 0x00000400000000,
	FLAG_WALL_LINE_FS_W          = 0x00000800000000,
	FLAG_WALL_LINE_FE_N          = 0x00001000000000,
	FLAG_WALL_LINE_FW_N          = 0x00002000000000,
	FLAG_WALL_LINE_FE_S          = 0x00004000000000,
	FLAG_WALL_LINE_FW_S          = 0x00008000000000,
	FLAG_WALL_LOBE_N             = 0x00010000000000,
	FLAG_WALL_LOBE_S             = 0x00020000000000,
	FLAG_WALL_LOBE_E             = 0x00040000000000,
	FLAG_WALL_LOBE_W             = 0x00080000000000,
	FLAG_WALL_TOP_GAP            = 0x00100000000000,
	FLAG_ARCH_ROT_TO_E           = 0x00000001000000,
	FLAG_ARCH_MIRROR             = 0x00000002000000,
	PROP_CHAIR_1                 = 0x01000000000000, # scattered clutter, see '_gen_props' below. a tile carries at most one prop, so these are plain values, not bit flags
	PROP_CHAIR_2                 = 0x02000000000000, # scattered clutter, see '_gen_props' below. a tile carries at most one prop, so these are plain values, not bit flags
	PROP_CHAIR_3                 = 0x03000000000000, # scattered clutter, see '_gen_props' below. a tile carries at most one prop, so these are plain values, not bit flags
	PROP_STOOL_1                 = 0x04000000000000, # scattered clutter, see '_gen_props' below. a tile carries at most one prop, so these are plain values, not bit flags
	PROP_BIN_1                   = 0x05000000000000,
	INVALID                      = 0x7FFFFFFFFFFFFFFF
}

#
#               FW_N | FE_N
#  FN_W    FN_W/FW_N | FE_N/FN_E   FN_E
#  ------------------+-------------------
#  FS_W    FS_W/FW_S | FE_S/FS_E   FS_E
#               FW_S | FE_S

enum WallFace {
	FN_E         = 0x01, # FacingNorth, on eastern 'lobe' 
	FS_E         = 0x02,
	FN_W         = 0x04,
	FS_W         = 0x08,
	FE_N         = 0x10,
	FW_N         = 0x20,
	FE_S         = 0x40,
	FW_S         = 0x80,
}

const all_wall_faces: Array[WallFace] = [WallFace.FN_E, WallFace.FS_E, WallFace.FN_W, WallFace.FS_W, WallFace.FE_N, WallFace.FW_N, WallFace.FE_S, WallFace.FW_S]
const all_props: Array[Pixel] = [
	Pixel.PROP_CHAIR_1,
	Pixel.PROP_CHAIR_2,
	Pixel.PROP_CHAIR_3,
	Pixel.PROP_STOOL_1,
	Pixel.PROP_BIN_1
]

class PropChances:
	var total_spawn_chance: float = 0.002
	var weights: Dictionary = {} # {Pixel, float}
	
	func _init() -> void:
		for v in all_props:
			weights[v] = 0.25
		# weights[Pixel.PROP_BIN_1] = 0.5


const NUM_PASSES_IN_GEN_BIOMES = 1 # change this everytime you change the amount of cases in 'match pass_index' below
func _gen_biomes(pass_index: int, ctx: Context) -> Pixel:
	var noise_upscale: float = 0.01
	
	match pass_index:
		0:
			if Vector2(ctx.x_flt, ctx.y_flt).length_squared() < (50*50):
				return Pixel.BIOME_ROOMS
			var noise := UtilsMath.fractal_noise_2d(ctx.x_flt * noise_upscale, ctx.y_flt * noise_upscale)
			if noise < 0.4:
				var grid_x := floori(ctx.x_flt / BIOME_HOLES_CELL_SIZE)
				var grid_y := floori(ctx.y_flt / BIOME_HOLES_CELL_SIZE)
				var grid_x_neg1 := floori((ctx.x_flt-1.0) / BIOME_HOLES_CELL_SIZE)
				var grid_y_neg1 := floori((ctx.y_flt-1.0) / BIOME_HOLES_CELL_SIZE)
				if _random_with_seed(hash(Vector2i(grid_x, grid_y))) < 0.04:
					return Pixel.BIOME_HOLES
				if _random_with_seed(hash(Vector2i(grid_x_neg1, grid_y))) < 0.04:
					return Pixel.BIOME_HOLES
				if _random_with_seed(hash(Vector2i(grid_x, grid_y_neg1))) < 0.04:
					return Pixel.BIOME_HOLES
				if _random_with_seed(hash(Vector2i(grid_x_neg1, grid_y_neg1))) < 0.04:
					return Pixel.BIOME_HOLES
				return Pixel.BIOME_ROOMS
			if noise < 0.44:
				return Pixel.BIOME_ARCHES
			if noise < 0.6:
				return Pixel.BIOME_MESS
			if noise < 0.62:
				return Pixel.BIOME_ARCHES
			else:
				return Pixel.BIOME_PILLARS

			# var grid_low_x: int = int(roundf(float(ctx.x) / 40.0))
			# var grid_low_y: int = int(roundf(float(ctx.y) / 40.0))
			# var random: float = _random_with_seed(hash(Vector2i(grid_low_x, grid_low_y)))
			# if random < 0.2:
			# 	return Pixel.BIOME_PILLARS
			# if random < 0.6:
			# 	return Pixel.BIOME_MESS
			# else:
			# 	return Pixel.BIOME_ROOMS
	return Pixel.INVALID



func _test(pass_index: int, ctx: Context) -> Pixel:
	var pp: PreviousPass = ctx.previous_pass
	
	match pass_index:
		0:
			if ctx.x == -2 && ctx.y == 2: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == -2 && ctx.y == -2: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 2 && ctx.y == -2: return Pixel.TILE_CEILING_LIGHT
			# if ctx.x == 5 && ctx.y == 4: return Pixel.TILE_CEILING_LIGHT_BLINKING
			if ctx.x == 2 && ctx.y == 2: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 10 && ctx.y == 10: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 2 && ctx.y == 10: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 10 && ctx.y == 2: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 6 && ctx.y == 6: return Pixel.TILE_CEILING_LIGHT
			
			for x in range(4, 9):
				if ctx.x == x && ctx.y == 4: 
					if x <= 4:
						return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FN_E | Pixel.FLAG_WALL_SKIRT_FW_S | Pixel.FLAG_WALL_LINE_FW_S)
					elif x >= 8:
						return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FN_W)
					return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FN_E | Pixel.FLAG_WALL_SKIRT_FN_W)

				if ctx.x == x && ctx.y == 8: 
					if x <= 4:
						return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FS_E | Pixel.FLAG_WALL_SKIRT_FW_N | Pixel.FLAG_WALL_LINE_FW_N)
					elif x >= 8:
						return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FS_W)
					return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FS_E | Pixel.FLAG_WALL_LINE_FS_W)
					
			for y in range(5, 8):
				if ctx.x == 4 && ctx.y == y:
					return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FW_N | Pixel.FLAG_WALL_LINE_FW_S | Pixel.FLAG_WALL_SKIRT_FW_N | Pixel.FLAG_WALL_SKIRT_FW_S)
					
				if ctx.x == 8 && ctx.y == y: return Pixel.TILE_WALL

			if ctx.x == 9 && ctx.y == 5: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 10 && ctx.y == 5: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)

			# second box
			if ctx.x == 22 && ctx.y == 2: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 30 && ctx.y == 10: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 22 && ctx.y == 10: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 30 && ctx.y == 2: return Pixel.TILE_CEILING_LIGHT
			for x in range(24, 29):
				if ctx.x == x && ctx.y == 4: return Pixel.TILE_WALL
				if ctx.x == x && ctx.y == 8: return Pixel.TILE_WALL
			for y in range(5, 8):
				if ctx.x == 24 && ctx.y == y: return Pixel.TILE_WALL
				if ctx.x == 28 && ctx.y == y: return Pixel.TILE_WALL

			if ctx.x == 29 && ctx.y == 6: return Pixel.TILE_WALL
			if ctx.x == 26 && ctx.y == 9: return Pixel.TILE_WALL
			if ctx.x == 23 && ctx.y == 6: return Pixel.TILE_WALL
			if ctx.x == 26 && ctx.y == 3: return Pixel.TILE_WALL
			
			# third box
			if ctx.x == 22 && ctx.y == 22: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 30 && ctx.y == 30: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 22 && ctx.y == 30: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 30 && ctx.y == 22: return Pixel.TILE_CEILING_LIGHT
			for x in range(24, 29):
				if ctx.x == x && ctx.y == 24: return Pixel.TILE_WALL
				if ctx.x == x && ctx.y == 28: return Pixel.TILE_WALL
			for y in range(25, 28):
				if ctx.x == 24 && ctx.y == y: return Pixel.TILE_WALL
				if ctx.x == 28 && ctx.y == y: return Pixel.TILE_WALL

			if ctx.x == 29 && ctx.y == 26: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 26 && ctx.y == 29: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 23 && ctx.y == 26: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 26 && ctx.y == 23: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)

			if ctx.x == 29 && ctx.y == 28: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 24 && ctx.y == 29: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 23 && ctx.y == 24: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 28 && ctx.y == 23: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			
			# 4th box
			if ctx.x == 22 && ctx.y == 42: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 30 && ctx.y == 50: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 22 && ctx.y == 50: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 30 && ctx.y == 42: return Pixel.TILE_CEILING_LIGHT
			for x in range(24, 29):
				if ctx.x == x && ctx.y == 44: return Pixel.TILE_WALL
				if ctx.x == x && ctx.y == 48: return Pixel.TILE_WALL
			for y in range(45, 48):
				if ctx.x == 24 && ctx.y == y: return Pixel.TILE_WALL
				if ctx.x == 28 && ctx.y == y: return Pixel.TILE_WALL

			if ctx.x == 28 && ctx.y == 49: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 23 && ctx.y == 48: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 24 && ctx.y == 43: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			if ctx.x == 29 && ctx.y == 44: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_TOP_GAP)
			
			
			# X tile
			if ctx.x == 1 && ctx.y == 22: return Pixel.TILE_WALL
			if ctx.x == 2 && ctx.y == 22: return Pixel.TILE_WALL
			if ctx.x == 3 && ctx.y == 22: return Pixel.TILE_WALL
			if ctx.x == 2 && ctx.y == 21: return Pixel.TILE_WALL
			if ctx.x == 2 && ctx.y == 23: return Pixel.TILE_WALL
			if ctx.x == 3 && ctx.y == 24: return Pixel.TILE_CEILING_LIGHT
			
			# wall props
			if ctx.x == 1 && ctx.y == 42: return with_flag(Pixel.TILE_WALL,  Pixel.FLAG_WALL_SKIRT_FN_E |                              Pixel.FLAG_WALL_SKIRT_FS_E                             )
			if ctx.x == 2 && ctx.y == 42: return with_flag(Pixel.TILE_WALL,  Pixel.FLAG_WALL_SKIRT_FN_E | Pixel.FLAG_WALL_SKIRT_FN_W | Pixel.FLAG_WALL_SKIRT_FS_E | Pixel.FLAG_WALL_SKIRT_FS_W)
			if ctx.x == 3 && ctx.y == 42: return with_flag(Pixel.TILE_WALL,                               Pixel.FLAG_WALL_SKIRT_FN_W |                              Pixel.FLAG_WALL_SKIRT_FS_W)
			if ctx.x == 5 && ctx.y == 42: return with_flag(Pixel.TILE_WALL,  Pixel.FLAG_WALL_SKIRT_FN_E                             )
			if ctx.x == 6 && ctx.y == 42: return with_flag(Pixel.TILE_WALL,  Pixel.FLAG_WALL_SKIRT_FN_E | Pixel.FLAG_WALL_SKIRT_FN_W)
			if ctx.x == 7 && ctx.y == 42: return with_flag(Pixel.TILE_WALL,                               Pixel.FLAG_WALL_SKIRT_FN_W)
			if ctx.x == 9 && ctx.y == 42: return with_flag(Pixel.TILE_WALL,  Pixel.FLAG_WALL_SKIRT_FS_E                             )
			if ctx.x == 10 && ctx.y == 42: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FS_E | Pixel.FLAG_WALL_SKIRT_FS_W)
			if ctx.x == 11 && ctx.y == 42: return with_flag(Pixel.TILE_WALL,                              Pixel.FLAG_WALL_SKIRT_FS_W)
			if ctx.x == 4 && ctx.y == 43: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 0 && ctx.y == 41: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 8 && ctx.y == 41: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 12 && ctx.y == 43: return Pixel.TILE_CEILING_LIGHT
			
			if ctx.x == 1 && ctx.y == 48: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FN_E                             | Pixel.FLAG_WALL_LINE_FS_E                            )
			if ctx.x == 2 && ctx.y == 48: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FN_E | Pixel.FLAG_WALL_LINE_FN_W | Pixel.FLAG_WALL_LINE_FS_E | Pixel.FLAG_WALL_LINE_FS_W)
			if ctx.x == 3 && ctx.y == 48: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FN_W |                             Pixel.FLAG_WALL_LINE_FS_W)
			if ctx.x == 5 && ctx.y == 48: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FN_E                            )
			if ctx.x == 6 && ctx.y == 48: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FN_E | Pixel.FLAG_WALL_LINE_FN_W)
			if ctx.x == 7 && ctx.y == 48: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FN_W)
			if ctx.x == 9 && ctx.y == 48: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FS_E                             )
			if ctx.x == 10 && ctx.y == 48: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FS_E | Pixel.FLAG_WALL_LINE_FS_W)
			if ctx.x == 11 && ctx.y == 48: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FS_W)
			if ctx.x == 4 && ctx.y == 49: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 0 && ctx.y == 47: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 8 && ctx.y == 47: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 12 && ctx.y == 49: return Pixel.TILE_CEILING_LIGHT

			if ctx.x == 1 && ctx.y == 54: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FN_E |                             Pixel.FLAG_WALL_LINE_FS_E |                             Pixel.FLAG_WALL_SKIRT_FN_E                              | Pixel.FLAG_WALL_SKIRT_FS_E                             )
			if ctx.x == 2 && ctx.y == 54: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FN_E | Pixel.FLAG_WALL_LINE_FN_W | Pixel.FLAG_WALL_LINE_FS_E | Pixel.FLAG_WALL_LINE_FS_W | Pixel.FLAG_WALL_SKIRT_FN_E | Pixel.FLAG_WALL_SKIRT_FN_W | Pixel.FLAG_WALL_SKIRT_FS_E | Pixel.FLAG_WALL_SKIRT_FS_W)
			if ctx.x == 3 && ctx.y == 54: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FN_W |                             Pixel.FLAG_WALL_LINE_FS_W |                              Pixel.FLAG_WALL_SKIRT_FN_W |                              Pixel.FLAG_WALL_SKIRT_FS_W)
			if ctx.x == 5 && ctx.y == 54: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FN_E |                             Pixel.FLAG_WALL_SKIRT_FN_E                             )
			if ctx.x == 6 && ctx.y == 54: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FN_E | Pixel.FLAG_WALL_LINE_FN_W | Pixel.FLAG_WALL_SKIRT_FN_E | Pixel.FLAG_WALL_SKIRT_FN_W)
			if ctx.x == 7 && ctx.y == 54: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FN_W |                              Pixel.FLAG_WALL_SKIRT_FN_W)
			if ctx.x == 9 && ctx.y == 54: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FS_E                              | Pixel.FLAG_WALL_SKIRT_FS_E                             )
			if ctx.x == 10 && ctx.y == 54: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FS_E | Pixel.FLAG_WALL_LINE_FS_W | Pixel.FLAG_WALL_SKIRT_FS_E | Pixel.FLAG_WALL_SKIRT_FS_W)
			if ctx.x == 11 && ctx.y == 54: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FS_W |                              Pixel.FLAG_WALL_SKIRT_FS_W)
			if ctx.x == 4 && ctx.y == 55: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 0 && ctx.y == 53: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 8 && ctx.y == 53: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 12 && ctx.y == 55: return Pixel.TILE_CEILING_LIGHT
			
			if ctx.x == 2 && ctx.y == 65: return with_flag(Pixel.TILE_WALL,                              Pixel.FLAG_WALL_SKIRT_FE_S                              | Pixel.FLAG_WALL_SKIRT_FW_S)
			if ctx.x == 2 && ctx.y == 66: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FE_N | Pixel.FLAG_WALL_SKIRT_FE_S | Pixel.FLAG_WALL_SKIRT_FW_N | Pixel.FLAG_WALL_SKIRT_FW_S)
			if ctx.x == 2 && ctx.y == 67: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FE_N |                              Pixel.FLAG_WALL_SKIRT_FW_N)
			if ctx.x == 2 && ctx.y == 69: return with_flag(Pixel.TILE_WALL,                              Pixel.FLAG_WALL_SKIRT_FE_S)
			if ctx.x == 2 && ctx.y == 70: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FE_N | Pixel.FLAG_WALL_SKIRT_FE_S)
			if ctx.x == 2 && ctx.y == 71: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FE_N                             )
			if ctx.x == 2 && ctx.y == 73: return with_flag(Pixel.TILE_WALL,                              Pixel.FLAG_WALL_SKIRT_FW_S)
			if ctx.x == 2 && ctx.y == 74: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FW_N | Pixel.FLAG_WALL_SKIRT_FW_S)
			if ctx.x == 2 && ctx.y == 75: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_SKIRT_FW_N                             )
			if ctx.x == 3 && ctx.y == 64: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 1 && ctx.y == 68: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 3 && ctx.y == 72: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 1 && ctx.y == 76: return Pixel.TILE_CEILING_LIGHT

			if ctx.x == 6 && ctx.y == 65: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FE_S |                             Pixel.FLAG_WALL_LINE_FW_S)
			if ctx.x == 6 && ctx.y == 66: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FE_N | Pixel.FLAG_WALL_LINE_FE_S | Pixel.FLAG_WALL_LINE_FW_N | Pixel.FLAG_WALL_LINE_FW_S)
			if ctx.x == 6 && ctx.y == 67: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FE_N |                             Pixel.FLAG_WALL_LINE_FW_N)
			if ctx.x == 6 && ctx.y == 69: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FE_S)
			if ctx.x == 6 && ctx.y == 70: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FE_N | Pixel.FLAG_WALL_LINE_FE_S)
			if ctx.x == 6 && ctx.y == 71: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FE_N                            )
			if ctx.x == 6 && ctx.y == 73: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FW_S)
			if ctx.x == 6 && ctx.y == 74: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FW_N | Pixel.FLAG_WALL_LINE_FW_S)
			if ctx.x == 6 && ctx.y == 75: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FW_N                            )
			if ctx.x == 7 && ctx.y == 64: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 5 && ctx.y == 68: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 7 && ctx.y == 72: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 5 && ctx.y == 76: return Pixel.TILE_CEILING_LIGHT
			
			if ctx.x == 10 && ctx.y == 65: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FE_S                             | Pixel.FLAG_WALL_LINE_FW_S                              | Pixel.FLAG_WALL_SKIRT_FE_S                              | Pixel.FLAG_WALL_SKIRT_FW_S)
			if ctx.x == 10 && ctx.y == 66: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FE_N | Pixel.FLAG_WALL_LINE_FE_S | Pixel.FLAG_WALL_LINE_FW_N | Pixel.FLAG_WALL_LINE_FW_S | Pixel.FLAG_WALL_SKIRT_FE_N | Pixel.FLAG_WALL_SKIRT_FE_S | Pixel.FLAG_WALL_SKIRT_FW_N | Pixel.FLAG_WALL_SKIRT_FW_S)
			if ctx.x == 10 && ctx.y == 67: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FE_N                             | Pixel.FLAG_WALL_LINE_FW_N |                             Pixel.FLAG_WALL_SKIRT_FE_N |                              Pixel.FLAG_WALL_SKIRT_FW_N                             )
			if ctx.x == 10 && ctx.y == 69: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FE_S                              | Pixel.FLAG_WALL_SKIRT_FE_S)
			if ctx.x == 10 && ctx.y == 70: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FE_N | Pixel.FLAG_WALL_LINE_FE_S | Pixel.FLAG_WALL_SKIRT_FE_N | Pixel.FLAG_WALL_SKIRT_FE_S)
			if ctx.x == 10 && ctx.y == 71: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FE_N |                             Pixel.FLAG_WALL_SKIRT_FE_N                             )
			if ctx.x == 10 && ctx.y == 73: return with_flag(Pixel.TILE_WALL,                             Pixel.FLAG_WALL_LINE_FW_S |                              Pixel.FLAG_WALL_SKIRT_FW_S)
			if ctx.x == 10 && ctx.y == 74: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FW_N | Pixel.FLAG_WALL_LINE_FW_S | Pixel.FLAG_WALL_SKIRT_FW_N | Pixel.FLAG_WALL_SKIRT_FW_S)
			if ctx.x == 10 && ctx.y == 75: return with_flag(Pixel.TILE_WALL, Pixel.FLAG_WALL_LINE_FW_N |                             Pixel.FLAG_WALL_SKIRT_FW_N                             )
			if ctx.x == 11 && ctx.y == 64: return Pixel.TILE_CEILING_LIGHT
			if ctx.x ==  9 && ctx.y == 68: return Pixel.TILE_CEILING_LIGHT
			if ctx.x == 11 && ctx.y == 72: return Pixel.TILE_CEILING_LIGHT
			if ctx.x ==  9 && ctx.y == 76: return Pixel.TILE_CEILING_LIGHT
			
			
			# arches
			if ctx.x == 8 && ctx.y == 12: return Pixel.TILE_ARCH
			if ctx.x == 8 && ctx.y == 11: return with_flag(Pixel.TILE_ARCH, Pixel.FLAG_ARCH_MIRROR)

			if ctx.x == 11 && ctx.y == 8: return with_flag(Pixel.TILE_ARCH, Pixel.FLAG_ARCH_ROT_TO_E | Pixel.FLAG_ARCH_MIRROR)
			if ctx.x == 12 && ctx.y == 8: return with_flag(Pixel.TILE_ARCH, Pixel.FLAG_ARCH_ROT_TO_E)
			
			if ctx.x == 36 && ctx.y == 8: return with_flag(Pixel.TILE_EMPTY, Pixel.FLAG_FLOOR_HOLE)
			if ctx.x == 37 && ctx.y == 8: return with_flag(Pixel.TILE_EMPTY, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_ROT_90)
			if ctx.x == 36 && ctx.y == 9: return with_flag(Pixel.TILE_EMPTY, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_MIRROR)
			if ctx.x == 37 && ctx.y == 9: return with_flag(Pixel.TILE_CEILING_LIGHT, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_MIRROR | Pixel.FLAG_FLOOR_ROT_90)

			if ctx.x == -27 && ctx.y == 6: return Pixel.TILE_WALL
			if ctx.x == -27 && ctx.y == 7: return Pixel.TILE_WALL
			if ctx.x == -27 && ctx.y == 8: return Pixel.TILE_WALL
			if ctx.x == -27 && ctx.y == 9: return Pixel.TILE_WALL
			if ctx.x == -27 && ctx.y == 10: return Pixel.TILE_WALL

			if ctx.x == -30 && ctx.y == 8: return with_flag(Pixel.TILE_CEILING_LIGHT, Pixel.FLAG_FLOOR_HOLE)
			
			# FLAG_FLOOR_HOLE
			return Pixel.TILE_EMPTY
		
		1:
			#if pp.wall_c:
				#var wall_face: WallFace = WallFace.FN_E
				#var fn_e_hash: int = _get_wall_face_hash(ctx, wall_face)
				#var wall_hash: int = _get_wall_section_hash(ctx)
				#print("wallhash [" + str(ctx.x) + "," + str(ctx.y) + ", " + str(wall_face) + "] = " + str(fn_e_hash))
			return _connect_lobes(ctx, pp.pixel_c)
		
		2: 
			return _handle_walltypes(ctx, _connect_lobes(ctx, pp.pixel_c))

	return Pixel.INVALID



func _gen(pass_index: int, ctx: Context) -> Pixel:
	# return _test(pass_index, ctx)
	
	var pp: PreviousPass = ctx.previous_pass
	var retval: Pixel = Pixel.INVALID
	if pass_index < NUM_PASSES_IN_GEN_BIOMES:
		retval = _gen_biomes(pass_index, ctx)
	else:
		var biome_pass_index: int = pass_index - NUM_PASSES_IN_GEN_BIOMES
		match pp.biome_c:
			Pixel.BIOME_MESS:
				retval = _gen_biome_mess(biome_pass_index, ctx)
			Pixel.BIOME_ROOMS:
				retval = _gen_biome_rooms(biome_pass_index, ctx)
			Pixel.BIOME_ARCHES:
				retval = _gen_biome_arches(biome_pass_index, ctx)
			Pixel.BIOME_PILLARS:
				retval = _gen_biome_pillars(biome_pass_index, ctx)
			Pixel.BIOME_HOLES:
				retval = _gen_biome_holes(biome_pass_index, ctx)
	
	# force empty area at spawn point
	if Vector2(ctx.y, ctx.x).distance_to(Vector2(0,0)) < 10 && retval != Pixel.INVALID && pp.wall_c:
		retval = pp.with_tile(Pixel.TILE_EMPTY)

	# do not allow any props withing a certain radius
	if Vector2(ctx.y, ctx.x).distance_to(Vector2(0,0)) < 20 && retval != Pixel.INVALID:
		retval = retval & ~PROP_MASK
	
	return retval

func _gen_biome_mess(pass_index: int, ctx: Context) -> Pixel:
	var pp: PreviousPass = ctx.previous_pass
	var num_neighbour_walls: int = 0;
	if pp.wall_w: num_neighbour_walls = num_neighbour_walls + 1
	if pp.wall_e: num_neighbour_walls = num_neighbour_walls + 1
	if pp.wall_s: num_neighbour_walls = num_neighbour_walls + 1
	if pp.wall_n: num_neighbour_walls = num_neighbour_walls + 1
	
	match pass_index:
		0:
			if ctx.random() > 0.9:
				return pp.with_tile(Pixel.TILE_WALL)
			if _ceiling_light(ctx, 0.7, 5, 2):
				# make some lights blinking
				if ctx.random() < CHANCE_BLINKING_LIGHT:
					return pp.with_tile(Pixel.TILE_CEILING_LIGHT_BLINKING)
				return pp.with_tile(Pixel.TILE_CEILING_LIGHT)
			return pp.with_tile(Pixel.TILE_EMPTY)
		
		1:
			if num_neighbour_walls > 0 && !pp.wall_c:
				if ctx.random() > 0.75:
					return pp.with_tile(Pixel.TILE_WALL)
			return pp.no_change()
			
		2:
			if _is_isolated_wall_dot(ctx):
				return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()
		
		3,4,5,6,7,8,9:
			if ctx.random() > 0.1:
				if _extend_walls(ctx):
					return pp.with_tile(Pixel.TILE_WALL)
			return pp.no_change()
		
		10:
			if ctx.random() > 0.1:
				if _extend_walls(ctx):
					return pp.with_tile(Pixel.TILE_WALL)
			if _is_isolated_wall_dot(ctx):
				return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()
		
		11:
			return _handle_walltypes(ctx, _connect_lobes(ctx, pp.pixel_c))
		
		12: # props, must stay the last pass so every wall it looks at is final
			var prop_chances := PropChances.new()
			prop_chances.total_spawn_chance *= 0.3
			return _gen_props(ctx, prop_chances)
		
		#11:
			#if pp.wall_c && _find_distance_to_deadend(pp, ctx, 5) < 3:
				#return pp.with_tile(Pixel.TILE_WALL_TOP_GAP)
			#return pp.no_change()
		
	return Pixel.INVALID

#const NUM_PASSES_BIOME_ROOMS = 13
const BIOME_ROOMS_CELL_SIZE = 7
const BIOME_HOLES_CELL_SIZE = 14
func _gen_biome_rooms(pass_index: int, ctx: Context) -> Pixel:
	var pp: PreviousPass = ctx.previous_pass
	
	var grid_x := floori(ctx.x_flt / BIOME_ROOMS_CELL_SIZE)
	var grid_y := floori(ctx.y_flt / BIOME_ROOMS_CELL_SIZE)
	var grid_local_x := (ctx.x - (grid_x * BIOME_ROOMS_CELL_SIZE))
	var grid_local_y := (ctx.y - (grid_y * BIOME_ROOMS_CELL_SIZE))

	var noise_upscale: float = 0.4
	
	match pass_index:
		0: # grid
			var should_be_wall: bool = grid_local_x == 0 || grid_local_y == 0 # cell borders
			if should_be_wall: # openings
				var noise := UtilsMath.fractal_noise_2d(ctx.x_flt * noise_upscale, ctx.y_flt * noise_upscale)
				if noise > 0.55:
					should_be_wall = false
			if should_be_wall:
				return pp.with_tile(Pixel.TILE_WALL)
			return pp.with_tile(Pixel.TILE_EMPTY)

		1: # close open corners
			if _is_open_corner(ctx):
				return pp.with_tile(Pixel.TILE_WALL)
			return pp.no_change()

		2: # filter small walls
			if pp.wall_c && _is_wall_length_lesser_then(pp, ctx, 4):
				return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()

		3: # lights
			if !pp.wall_c:
				if _ceiling_light(ctx, 0.1, 4, 2):
					# make some lights blinking
					if ctx.random() < CHANCE_BLINKING_LIGHT:
						return pp.with_tile(Pixel.TILE_CEILING_LIGHT_BLINKING)
					return pp.with_tile(Pixel.TILE_CEILING_LIGHT)
			return pp.no_change()
		
		4: # half-walls
			if pp.wall_c && _is_wall_deadend(ctx) && ctx.random() > 0.70:
				var distance_to_deadend: int = _find_distance_to_deadend(pp, ctx, 5)
				var distance_to_junction: int = _find_distance_to_junction(pp, ctx, 5)
				if distance_to_deadend >= 0 && distance_to_junction >= 0:
					var total: int = distance_to_deadend + distance_to_junction
					if total <= 3:
						return with_flag(pp.with_tile(Pixel.TILE_WALL), Pixel.FLAG_WALL_TOP_GAP)
			return pp.no_change()
			
		5, 6, 7: # expand half-walls
			if pp.wall_c && !_is_junction(ctx):
				if has_flag(pp.pixel_n, Pixel.FLAG_WALL_TOP_GAP): return with_flag(pp.pixel_c, Pixel.FLAG_WALL_TOP_GAP)
				if has_flag(pp.pixel_s, Pixel.FLAG_WALL_TOP_GAP): return with_flag(pp.pixel_c, Pixel.FLAG_WALL_TOP_GAP)
				if has_flag(pp.pixel_w, Pixel.FLAG_WALL_TOP_GAP): return with_flag(pp.pixel_c, Pixel.FLAG_WALL_TOP_GAP)
				if has_flag(pp.pixel_e, Pixel.FLAG_WALL_TOP_GAP): return with_flag(pp.pixel_c, Pixel.FLAG_WALL_TOP_GAP)
			return pp.no_change()
		
		8:
			return _handle_walltypes(ctx, _connect_lobes(ctx, pp.pixel_c))
		
		9: # props, must stay the last pass so every wall it looks at is final
			var prop_chances := PropChances.new()
			return _gen_props(ctx, prop_chances)
	
	return Pixel.INVALID

func _gen_biome_arches(pass_index: int, ctx: Context) -> Pixel:
	var pp: PreviousPass = ctx.previous_pass
	const grid_cell_size = 7
	var grid_x := floori(ctx.x_flt / grid_cell_size)
	var grid_y := floori(ctx.y_flt / grid_cell_size)
	var grid_local_x := (ctx.x - (grid_x * grid_cell_size))
	var grid_local_y := (ctx.y - (grid_y * grid_cell_size))

	var noise_upscale: float = 0.4
	
	match pass_index:
		0: # grid
			if grid_local_x == 0:
				return pp.with_tile(Pixel.TILE_ARCH)
			if grid_local_y == 0:
				return pp.with_tile(Pixel.TILE_ARCH)
			return pp.with_tile(Pixel.TILE_EMPTY)

		1: # openings
			if pp.tile_c == Pixel.TILE_ARCH:
				var noise := UtilsMath.fractal_noise_2d(ctx.x_flt * noise_upscale, ctx.y_flt * noise_upscale)
				if noise > 0.55:
					return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()
		
		2: # coridors
			return pp.no_change()

		3: # filter small walls
			if pp.wall_c && _is_wall_length_lesser_then(pp, ctx, 4):
				return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()

		4: # lights
			if !pp.wall_c:
				if _ceiling_light(ctx, 0.1, 4, 2):
					# make some lights blinking
					if ctx.random() < CHANCE_BLINKING_LIGHT:
						return pp.with_tile(Pixel.TILE_CEILING_LIGHT_BLINKING)
					return pp.with_tile(Pixel.TILE_CEILING_LIGHT)
			return pp.no_change()
		
		5:
			if pp.wall_c && _is_corner(ctx):
				return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()
		
		6:
			if pp.wall_c && _is_wall_length_lesser_then(pp, ctx, 5, 0, 0, false): 
				return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()
	
		7: # close open corners
			if _is_open_corner(ctx):
				return pp.with_tile(Pixel.TILE_WALL)
			var n: bool = (ctx.get_at_offset(pp.data,  0, -1) & TILE_MASK as Pixel) == Pixel.TILE_ARCH
			var s: bool = (ctx.get_at_offset(pp.data,  0,  1) & TILE_MASK as Pixel) == Pixel.TILE_ARCH
			var e: bool = (ctx.get_at_offset(pp.data, -1,  0) & TILE_MASK as Pixel) == Pixel.TILE_ARCH
			var w: bool = (ctx.get_at_offset(pp.data,  1,  0) & TILE_MASK as Pixel) == Pixel.TILE_ARCH
			if (n && s) || (w && e):
				return pp.with_tile(Pixel.TILE_ARCH)
			return pp.no_change()
	
		8: # alighn
			if pp.tile_c == Pixel.TILE_ARCH:# && ((ctx.x & 1) == 1 || (ctx.y & 1) == 1): 
				var n: bool = (ctx.get_at_offset(pp.data,  0, -1) & TILE_MASK as Pixel) == Pixel.TILE_ARCH
				var s: bool = (ctx.get_at_offset(pp.data,  0,  1) & TILE_MASK as Pixel) == Pixel.TILE_ARCH
				var e: bool = (ctx.get_at_offset(pp.data, -1,  0) & TILE_MASK as Pixel) == Pixel.TILE_ARCH
				var w: bool = (ctx.get_at_offset(pp.data,  1,  0) & TILE_MASK as Pixel) == Pixel.TILE_ARCH
				var pixel: Pixel = pp.pixel_c
				if (e || w):
					pixel = with_flag(pixel, Pixel.FLAG_ARCH_ROT_TO_E)
				if ((n || s) && (ctx.y & 1) == 1):
					pixel = with_flag(pixel, Pixel.FLAG_ARCH_MIRROR)
				if ((e || w) && (ctx.x & 1) == 1):
					pixel = with_flag(pixel, Pixel.FLAG_ARCH_MIRROR)
				return pixel
			return pp.no_change()
		
		9: # fix mis-alighned
			if !is_wall_arch(pp.tile_c):
				return pp.no_change() 
			var n: Pixel = (ctx.get_at_offset(pp.data,  0, -1) & TILE_MASK as Pixel)
			var s: Pixel = (ctx.get_at_offset(pp.data,  0,  1) & TILE_MASK as Pixel)
			var e: Pixel = (ctx.get_at_offset(pp.data, -1,  0) & TILE_MASK as Pixel)
			var w: Pixel = (ctx.get_at_offset(pp.data,  1,  0) & TILE_MASK as Pixel)
			
			# safety
			if !is_wall_arch(n) && !has_flag(pp.pixel_c, Pixel.FLAG_ARCH_ROT_TO_E) && !has_flag(pp.pixel_c, Pixel.FLAG_ARCH_MIRROR):
				if pp.wall_n: 
					return pp.with_tile(Pixel.TILE_WALL) 
				else: 
					return pp.with_tile(Pixel.TILE_EMPTY)
			if !is_wall_arch(s) && !has_flag(pp.pixel_c, Pixel.FLAG_ARCH_ROT_TO_E) && has_flag(pp.pixel_c, Pixel.FLAG_ARCH_MIRROR):
				if pp.wall_s: 
					return pp.with_tile(Pixel.TILE_WALL) 
				else: 
					return pp.with_tile(Pixel.TILE_EMPTY)
			if !is_wall_arch(e) && has_flag(pp.pixel_c, Pixel.FLAG_ARCH_ROT_TO_E) && !has_flag(pp.pixel_c, Pixel.FLAG_ARCH_MIRROR):
				if pp.wall_e: 
					return pp.with_tile(Pixel.TILE_WALL) 
				else: 
					return pp.with_tile(Pixel.TILE_EMPTY)
			if !is_wall_arch(w) && has_flag(pp.pixel_c, Pixel.FLAG_ARCH_ROT_TO_E) && has_flag(pp.pixel_c, Pixel.FLAG_ARCH_MIRROR):
				if pp.wall_w: 
					return pp.with_tile(Pixel.TILE_WALL) 
				else: 
					return pp.with_tile(Pixel.TILE_EMPTY)
			
			return pp.no_change()
	
		10:
			return _handle_walltypes(ctx, _connect_lobes(ctx, pp.pixel_c))
		
		11: # props, must stay the last pass so every wall it looks at is final
			var prop_chances := PropChances.new()
			prop_chances.total_spawn_chance *= 0.7
			return _gen_props(ctx, prop_chances)
		
	return Pixel.INVALID

func _gen_biome_pillars(pass_index: int, ctx: Context) -> Pixel:
	var pp: PreviousPass = ctx.previous_pass
	
	const grid_cell_size = 3
	var grid_x := floori(ctx.x_flt / grid_cell_size)
	var grid_y := floori(ctx.y_flt / grid_cell_size)
	var grid_local_x := (ctx.x - (grid_x * grid_cell_size))
	var grid_local_y := (ctx.y - (grid_y * grid_cell_size))
	
	match pass_index:
		0:
			if _ceiling_light(ctx, 1.0, 3, 1):
				return pp.with_tile(Pixel.TILE_CEILING_LIGHT)
			return pp.with_tile(Pixel.TILE_EMPTY)
		
		1: # make some lights blinking
			if pp.tile_c == Pixel.TILE_CEILING_LIGHT && ctx.random() < CHANCE_BLINKING_LIGHT:
				return pp.with_tile(Pixel.TILE_CEILING_LIGHT_BLINKING)
			return pp.no_change()
		
		2:
			var x_offset := 1
			var y_offset := 1
			if ((grid_local_x == x_offset + 0 && grid_local_y == y_offset + 0) || 
				(grid_local_x == x_offset + 0 && grid_local_y == y_offset + 1) ||
				(grid_local_x == x_offset + 1 && grid_local_y == y_offset + 0) || 
				(grid_local_x == x_offset + 1 && grid_local_y == y_offset + 1)):
					return pp.with_tile(Pixel.TILE_WALL)

		3,4,5,6,7,8:
			return pp.no_change()
		
		9:
			if pp.wall_c && _is_wall_length_lesser_then(pp, ctx, 4): 
				return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()
		
		10:
			return _connect_lobes(ctx, pp.pixel_c)
		
		# no props here!
		
	return Pixel.INVALID


func _gen_biome_holes(pass_index: int, ctx: Context) -> Pixel:
	var pp: PreviousPass = ctx.previous_pass
	
	#var local_pass: int = pass_index
	#var local_pass: int = (pass_index - NUM_PASSES_BIOME_ROOMS)
	#if local_pass < 0:
	#	return _gen_biome_rooms(pass_index, ctx)
	
	var grid_x := floori(ctx.x_flt / BIOME_HOLES_CELL_SIZE)
	var grid_y := floori(ctx.y_flt / BIOME_HOLES_CELL_SIZE)
	var grid_local_x := (ctx.x - (grid_x * BIOME_HOLES_CELL_SIZE))
	var grid_local_y := (ctx.y - (grid_y * BIOME_HOLES_CELL_SIZE))

	var noise_upscale: float = 0.4
	
	match pass_index:
		0: # grid
			var should_be_wall: bool = grid_local_x == 0 || grid_local_y == 0 # cell borders
			if should_be_wall: # openings
				var noise := UtilsMath.fractal_noise_2d(ctx.x_flt * noise_upscale, ctx.y_flt * noise_upscale)
				if noise > 0.65:
					should_be_wall = false
			if should_be_wall:
				return pp.with_tile(Pixel.TILE_WALL)
			return pp.with_tile(Pixel.TILE_EMPTY)

		1: # close open corners
			if _is_open_corner(ctx):
				return pp.with_tile(Pixel.TILE_WALL)
			return pp.no_change()

		2: # filter small walls
			if pp.wall_c && _is_wall_length_lesser_then(pp, ctx, 4):
				return pp.with_tile(Pixel.TILE_EMPTY)
			return pp.no_change()

		3: # lights
			if !pp.wall_c:
				if _ceiling_light(ctx, 0.1, 4, 2):
					# make some lights blinking
					if ctx.random() < CHANCE_BLINKING_LIGHT:
						return pp.with_tile(Pixel.TILE_CEILING_LIGHT_BLINKING)
					return pp.with_tile(Pixel.TILE_CEILING_LIGHT)
			return pp.no_change()
		
		4: # half-walls
			if pp.wall_c && _is_wall_deadend(ctx) && ctx.random() > 0.70:
				var distance_to_deadend: int = _find_distance_to_deadend(pp, ctx, 5)
				var distance_to_junction: int = _find_distance_to_junction(pp, ctx, 5)
				if distance_to_deadend >= 0 && distance_to_junction >= 0:
					var total: int = distance_to_deadend + distance_to_junction
					if total <= 3:
						return with_flag(pp.with_tile(Pixel.TILE_WALL), Pixel.FLAG_WALL_TOP_GAP)
			return pp.no_change()
			
		5, 6, 7: # expand half-walls
			if pp.wall_c && !_is_junction(ctx):
				if has_flag(pp.pixel_n, Pixel.FLAG_WALL_TOP_GAP): return with_flag(pp.pixel_c, Pixel.FLAG_WALL_TOP_GAP)
				if has_flag(pp.pixel_s, Pixel.FLAG_WALL_TOP_GAP): return with_flag(pp.pixel_c, Pixel.FLAG_WALL_TOP_GAP)
				if has_flag(pp.pixel_w, Pixel.FLAG_WALL_TOP_GAP): return with_flag(pp.pixel_c, Pixel.FLAG_WALL_TOP_GAP)
				if has_flag(pp.pixel_e, Pixel.FLAG_WALL_TOP_GAP): return with_flag(pp.pixel_c, Pixel.FLAG_WALL_TOP_GAP)
			return pp.no_change()
		
		8:
			return _handle_walltypes(ctx, _connect_lobes(ctx, pp.pixel_c))
		
		9: # props, must stay the last pass so every wall it looks at is final
			if !is_empty_floor(pp.pixel_c):
				return pp.no_change()
				
			var num_hole_biome_pixels_in_cell: int = 0
			var start_x: int = (-grid_local_x) + 1
			var start_y: int = (-grid_local_y) + 1
			for y in range(start_y, start_y + (BIOME_HOLES_CELL_SIZE-2)):
				for x in range(start_x, start_x + (BIOME_HOLES_CELL_SIZE-2)):
					var pixel_biome: Pixel = ctx.get_at_offset(pp.data, x, y)  & BIOME_MASK
					if pixel_biome == Pixel.BIOME_HOLES:
						num_hole_biome_pixels_in_cell = num_hole_biome_pixels_in_cell + 1
			
			if num_hole_biome_pixels_in_cell != (BIOME_HOLES_CELL_SIZE-2) * (BIOME_HOLES_CELL_SIZE-2):
				# cell it cut off from another biome. ignore holes as it wont be a square grid anymore.
				return pp.no_change()
				
			#var has_4_free_tiles: bool = false
			#var px00: Pixel = ctx.get_at_offset(pp.data, -(ctx.x & 1), -(ctx.y & 1))
			#var px01: Pixel = ctx.get_at_offset(pp.data, -(ctx.x & 1), (-(ctx.y & 1))+1)
			#var px10: Pixel = ctx.get_at_offset(pp.data, (-(ctx.x & 1))+1, -(ctx.y & 1))
			#var px11: Pixel = ctx.get_at_offset(pp.data, (-(ctx.x & 1))+1, (-(ctx.y & 1))+1)
			#if px00 & BIOME_MASK == Pixel.BIOME_HOLES && px01 & BIOME_MASK == Pixel.BIOME_HOLES && px10 & BIOME_MASK == Pixel.BIOME_HOLES && px11 & BIOME_MASK == Pixel.BIOME_HOLES:
				#has_4_free_tiles = is_empty_floor(px00) && is_empty_floor(px01) && is_empty_floor(px10) && is_empty_floor(px11)
				#
			if grid_local_x > 1 && grid_local_y > 1 && grid_local_x != BIOME_HOLES_CELL_SIZE && grid_local_y != BIOME_HOLES_CELL_SIZE:
				if (ctx.x & 1) == 0 && (ctx.y & 1) == 0:
					return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE)
				elif (ctx.x & 1) == 1 && (ctx.y & 1) == 0:
					return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_ROT_90)
				elif (ctx.x & 1) == 0 && (ctx.y & 1) == 1:
					return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_MIRROR)
				elif (ctx.x & 1) == 1 && (ctx.y & 1) == 1:
					return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_MIRROR | Pixel.FLAG_FLOOR_ROT_90)
			
			return pp.no_change()
			
		#10:
		#	return _handle_walltypes(ctx, _connect_lobes(ctx, pp.pixel_c))

			
	return Pixel.INVALID
#
	#match local_pass:
		##0:
			##if !is_empty_floor(pp.pixel_c):
				##return pp.no_change()
			##else:
				##var has_4_free_tiles: bool = false
				##var px00: Pixel = ctx.get_at_offset(pp.data, -(ctx.x & 1), -(ctx.y & 1))
				##var px01: Pixel = ctx.get_at_offset(pp.data, -(ctx.x & 1), (-(ctx.y & 1))+1)
				##var px10: Pixel = ctx.get_at_offset(pp.data, (-(ctx.x & 1))+1, -(ctx.y & 1))
				##var px11: Pixel = ctx.get_at_offset(pp.data, (-(ctx.x & 1))+1, (-(ctx.y & 1))+1)
				##if px00 & BIOME_MASK == Pixel.BIOME_HOLES && px01 & BIOME_MASK == Pixel.BIOME_HOLES && px10 & BIOME_MASK == Pixel.BIOME_HOLES && px11 & BIOME_MASK == Pixel.BIOME_HOLES:
					##has_4_free_tiles = is_empty_floor(px00) && is_empty_floor(px01) && is_empty_floor(px10) && is_empty_floor(px11)
				##
				##if has_4_free_tiles:
					##if (ctx.x & 1) == 0 && (ctx.y & 1) == 0:
						##return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE)
					##elif (ctx.x & 1) == 1 && (ctx.y & 1) == 0:
						##return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_ROT_90)
					##elif (ctx.x & 1) == 0 && (ctx.y & 1) == 1:
						##return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_MIRROR)
					##elif (ctx.x & 1) == 1 && (ctx.y & 1) == 1:
						##return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_MIRROR | Pixel.FLAG_FLOOR_ROT_90)
				##return pp.no_change()
		#
		#0: # grid
			#if grid_local_x == 0:
				#return pp.with_tile(Pixel.TILE_WALL)
			#if grid_local_y == 0:
				#return pp.with_tile(Pixel.TILE_WALL)
			#return pp.with_tile(Pixel.TILE_EMPTY)
#
		#1: # openings
			#if pp.tile_c == Pixel.TILE_WALL:
				#var noise_upscale: float = 0.4
				#var noise := UtilsMath.fractal_noise_2d(ctx.x_flt * noise_upscale, ctx.y_flt * noise_upscale)
				#if noise > 0.6:
					#return pp.with_tile(Pixel.TILE_EMPTY)
			#return pp.no_change()
				#
		#2:
			## return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE)
			#
			#return pp.no_change()
			#if !is_empty_floor(pp.pixel_c):
				#return pp.no_change()
				#
			#var num_hole_biome_pixels_in_cell: int = 0
			#var start_x: int = (-grid_local_x) + 1
			#var start_y: int = (-grid_local_y) + 1
			#for y in range(start_y, start_y + (BIOME_HOLES_CELL_SIZE-2)):
				#for x in range(start_x, start_x + (BIOME_HOLES_CELL_SIZE-2)):
					#var pixel_biome: Pixel = ctx.get_at_offset(pp.data, x, y)  & BIOME_MASK
					#if pixel_biome == Pixel.BIOME_HOLES:
						#num_hole_biome_pixels_in_cell = num_hole_biome_pixels_in_cell + 1
			#
			#if num_hole_biome_pixels_in_cell != (BIOME_HOLES_CELL_SIZE-2) * (BIOME_HOLES_CELL_SIZE-2):
				## cell it cut off from another biome. ignore holes as it wont be a square grid anymore.
				#return pp.no_change()
				#
			#if grid_local_x != 0 && grid_local_y != 0 && grid_local_x != BIOME_HOLES_CELL_SIZE && grid_local_y != BIOME_HOLES_CELL_SIZE:
				#if (ctx.x & 1) == 0 && (ctx.y & 1) == 0:
					#return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE)
				#elif (ctx.x & 1) == 1 && (ctx.y & 1) == 0:
					#return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_ROT_90)
				#elif (ctx.x & 1) == 0 && (ctx.y & 1) == 1:
					#return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_MIRROR)
				#elif (ctx.x & 1) == 1 && (ctx.y & 1) == 1:
					#return with_flag(pp.pixel_c, Pixel.FLAG_FLOOR_HOLE | Pixel.FLAG_FLOOR_MIRROR | Pixel.FLAG_FLOOR_ROT_90)
			#
			#return pp.no_change()
			#
#
	#return Pixel.INVALID

func _ceiling_light(ctx: Context, misplacement_chance: float, interval_range: int, offset: int) -> bool:
	#if(posmod(ctx.x, 5) == 1 && posmod(ctx.y, 5) == 1):
	#	return true
	
	#@warning_ignore("integer_division")
	#var grid_x = ctx.x / interval_range as int
	#@warning_ignore("integer_division")
	#var grid_y = ctx.y / interval_range as int

	var grid_x := floori(float(ctx.x) / float(interval_range))
	var grid_y := floori(float(ctx.y) / float(interval_range))
	var light_pos_x: int = (grid_x * interval_range) + offset
	var light_pos_y: int = (grid_y * interval_range) + offset
	var random: float = _random_with_seed(hash(Vector2i(grid_x, grid_y)))
	if random < misplacement_chance:
		if random < 0.25 * misplacement_chance:
			light_pos_x = light_pos_x+1
		elif random < 0.5 * misplacement_chance:
			light_pos_y = light_pos_y+1
		elif random < 0.75 * misplacement_chance:
			light_pos_x = light_pos_x-1
		else:
			light_pos_y = light_pos_y-1
		
	if ctx.x == light_pos_x && ctx.y == light_pos_y:
		return true
	return false

func _extend_walls(ctx: Context) -> bool:
	var pp: PreviousPass = ctx.previous_pass
	if !pp.wall_c:
		if _is_wall_at_offset(ctx, -1, -1) || _is_wall_at_offset(ctx, 1, -1) || _is_wall_at_offset(ctx, -1, 1) || _is_wall_at_offset(ctx, 1, 1): return false
		if pp.wall_w && _is_wall_at_offset(ctx, -2, 0) && !pp.wall_n && !pp.wall_s: return true
		if pp.wall_e && _is_wall_at_offset(ctx, 2, 0) && !pp.wall_n && !pp.wall_s: return true
		if pp.wall_n && _is_wall_at_offset(ctx, 0, -2) && !pp.wall_w && !pp.wall_e: return true
		if pp.wall_s && _is_wall_at_offset(ctx, 0, 2) && !pp.wall_w && !pp.wall_e: return true
	return false

func _retract_walls(ctx: Context) -> bool:
	var pp: PreviousPass = ctx.previous_pass
	if pp.wall_c:
		if pp.wall_n && !pp.wall_s: return true
		if pp.wall_s && !pp.wall_n: return true
		if pp.wall_w && !pp.wall_e: return true
		if pp.wall_e && !pp.wall_w: return true
	return false

func _is_isolated_wall_dot(ctx: Context) -> bool:
	var pp: PreviousPass = ctx.previous_pass
	if pp.wall_c:
		return !pp.wall_e && !pp.wall_w && !pp.wall_n && !pp.wall_s
	return false

func _is_isolated_wall_dot_at_offset(ctx: Context, offset_x: int, offset_y: int) -> bool:
	var c: bool = _is_wall_at_offset(ctx, offset_x, offset_y)
	if c:
		var n: bool = _is_wall_at_offset(ctx, offset_x, offset_y - 1)
		var s: bool = _is_wall_at_offset(ctx, offset_x, offset_y + 1)
		var e: bool = _is_wall_at_offset(ctx, offset_x + 1, offset_y)
		var w: bool = _is_wall_at_offset(ctx, offset_x - 1, offset_y)
		return !e && !w && !n && !s
	return false

static func is_wall(pixel: Pixel) -> bool:
	return pixel & WALL_MASK != 0

static func _is_wall_at_offset(ctx: Context, offset_x: int, offset_y: int) -> bool:
	return is_wall(ctx.get_at_offset(ctx.previous_pass.data, offset_x, offset_y))

static func with_flag(pixel: Pixel, flag: Pixel) -> Pixel:
	return (pixel as int | flag as int) as Pixel

static func has_flags(pixel: Pixel, flag: Pixel) -> bool:
	if pixel != Pixel.INVALID:
		return pixel & flag == flag
	return false

static func has_flag(pixel: Pixel, flag: Pixel) -> bool:
	if pixel != Pixel.INVALID:
		return pixel & flag != 0
	return false

static func is_wall_arch(pixel: Pixel) -> bool:
	var tile: Pixel = pixel & TILE_MASK as Pixel
	return tile == Pixel.TILE_ARCH

static func is_empty_floor(pixel: Pixel) -> bool:
	var tile: Pixel = pixel & TILE_MASK as Pixel
	return tile == Pixel.TILE_EMPTY || tile == Pixel.TILE_CEILING_LIGHT || tile == Pixel.TILE_CEILING_LIGHT

# callers read the prop through this helper so the prop bits are never masked by hand
static func get_prop(pixel: Pixel) -> Pixel:
	return pixel & PROP_MASK as Pixel

# replaces (instead of ORs) the prop field, because prop values are not individual bits and ORing two
# of them would produce a third, bogus prop
#static func _with_prop(pixel: Pixel, prop: Pixel) -> Pixel:
	#if prop & PROP_MASK as Pixel != prop:
		#push_error("argument given to 'with_prop' MUST be a prop value")
		#return pixel
	#return ((pixel & ~PROP_MASK) | (prop as int)) as Pixel

func _is_open_corner(ctx: Context) -> bool:
	var pp: PreviousPass = ctx.previous_pass
	if !pp.wall_c:
		if (pp.wall_w && _is_wall_at_offset(ctx, -2, 0)) && (pp.wall_n || pp.wall_s): return true
		if (pp.wall_e && _is_wall_at_offset(ctx, 2, 0)) && (pp.wall_n || pp.wall_s): return true
		if (pp.wall_n && _is_wall_at_offset(ctx, 0, -2)) && (pp.wall_e || pp.wall_w): return true
		if (pp.wall_s && _is_wall_at_offset(ctx, 0, 2)) && (pp.wall_e || pp.wall_w): return true
	return false

func _is_corner(ctx: Context) -> bool:
	var pp: PreviousPass = ctx.previous_pass
	if pp.wall_c:
		if pp.wall_n && pp.wall_e: return true
		if pp.wall_n && pp.wall_w: return true
		if pp.wall_s && pp.wall_e: return true
		if pp.wall_s && pp.wall_w: return true
		if pp.wall_w && pp.wall_n: return true
		if pp.wall_w && pp.wall_s: return true
		if pp.wall_e && pp.wall_n: return true
		if pp.wall_e && pp.wall_s: return true
	return false

func _is_wall_deadend(ctx: Context) -> bool:
	if ctx.previous_pass.wall_c:
		var wall_w: bool =  ctx.previous_pass.wall_w;
		var wall_e: bool =  ctx.previous_pass.wall_e;
		var wall_s: bool =  ctx.previous_pass.wall_s;
		var wall_n: bool =  ctx.previous_pass.wall_n;
		if(wall_w && !wall_n && !wall_s && !wall_e): return true
		if(!wall_w && wall_n && !wall_s && !wall_e): return true
		if(!wall_w && !wall_n && wall_s && !wall_e): return true
		if(!wall_w && !wall_n && !wall_s && wall_e): return true
	return false

# returns (0,0) if at a corner or intersection. direction is otherwise normalized.
func _get_wall_direction(ctx: Context) -> Vector2i:
	var pp: PreviousPass = ctx.previous_pass
	if pp.wall_c:
		if _is_junction(ctx):
			return Vector2i(0, 0)
		if _is_isolated_wall_dot(ctx):
			return Vector2i(0, 0)
		if pp.wall_n || pp.wall_s:
			return Vector2i(0, 1)
		if pp.wall_e || pp.wall_w:
			return Vector2i(1, 0)
	return Vector2i(0, 0)

func _get_wall_direction_at_offset(ctx: Context, offset_x: int, offset_y: int) -> Vector2i:
	if _is_wall_at_offset(ctx, offset_x, offset_y):
		if _is_junction_at_offset(ctx, offset_x, offset_y):
			return Vector2i(0, 0)
		if _is_isolated_wall_dot_at_offset(ctx, offset_x, offset_y):
			return Vector2i(0, 0)
		
		var n: bool = _is_wall_at_offset(ctx, offset_x, offset_y - 1)
		var s: bool = _is_wall_at_offset(ctx, offset_x, offset_y + 1)
		var e: bool = _is_wall_at_offset(ctx, offset_x + 1, offset_y)
		var w: bool = _is_wall_at_offset(ctx, offset_x - 1, offset_y)
		
		if n || s:
			return Vector2i(0, 1)
		if e || w:
			return Vector2i(1, 0)
	return Vector2i(0, 0)

func _has_wall_face_at_offset(ctx: Context, face: WallFace, offset_x: int, offset_y: int) -> bool:
	var c: bool = _is_wall_at_offset(ctx, offset_x, offset_y)
	
	if !c:
		return false
	
	match face:
		WallFace.FN_E, WallFace.FS_E: return _is_wall_at_offset(ctx, offset_x + 1, offset_y);
		WallFace.FN_W, WallFace.FS_W: return _is_wall_at_offset(ctx, offset_x - 1, offset_y);
		WallFace.FE_N, WallFace.FW_N: return _is_wall_at_offset(ctx, offset_x, offset_y - 1);
		WallFace.FE_S, WallFace.FW_S: return _is_wall_at_offset(ctx, offset_x, offset_y + 1);
	
	return false

# returns attached faces using the mask. so expect something like WallFace.FN_E | WallFace.FE_N
func _get_attached_faces_at_offset(ctx: Context, face: WallFace, offset_x: int, offset_y: int, accept_90_deg_angles: bool, include_self: bool = false) -> int:
	
	var test_x_c: int = clamp(ctx.lx + offset_x, 0, ctx.w - 1)
	var test_y_c: int = clamp(ctx.ly + offset_y, 0, ctx.h - 1)
	var c: bool = ctx.previous_pass.data[(test_x_c) + (test_y_c) * ctx.w] & WALL_MASK != 0
	
	if !c:
		return 0
	
	var retval: int = 0
	if include_self:
		retval |= int(face)
	
	#
	#               FW_N | FE_N
	#  FN_W    FN_W/FW_N | FE_N/FN_E   FN_E
	#  ------------------+-------------------
	#  FS_W    FS_W/FW_S | FE_S/FS_E   FS_E
	#               FW_S | FE_S
	
	match face:
		WallFace.FN_E:
			var test_x_n1: int = clamp(ctx.lx + (offset_x-1), 0, ctx.w - 1)
			var test_y_p1: int = clamp(ctx.ly + (offset_y+1), 0, ctx.h - 1)
			var n: bool = ctx.previous_pass.data[(test_x_c) + (test_y_p1) * ctx.w] & WALL_MASK != 0
			var w: bool = ctx.previous_pass.data[(test_x_n1) + (test_y_c) * ctx.w] & WALL_MASK != 0
			if accept_90_deg_angles && n:	retval |= int(WallFace.FE_N)
			if !n && w: 					retval |= int(WallFace.FN_W)
		WallFace.FN_W:
			var test_x_p1: int = clamp(ctx.lx + (offset_x+1), 0, ctx.w - 1)
			var test_y_p1: int = clamp(ctx.ly + (offset_y+1), 0, ctx.h - 1)
			var n: bool = ctx.previous_pass.data[(test_x_c) + (test_y_p1) * ctx.w] & WALL_MASK != 0
			var e: bool = ctx.previous_pass.data[(test_x_p1) + (test_y_c) * ctx.w] & WALL_MASK != 0
			if accept_90_deg_angles && n:	retval |= int(WallFace.FW_N)
			if !n && e:						retval |= int(WallFace.FN_E)
		WallFace.FS_E:
			var test_x_n1: int = clamp(ctx.lx + (offset_x-1), 0, ctx.w - 1)
			var test_y_n1: int = clamp(ctx.ly + (offset_y-1), 0, ctx.h - 1)
			var s: bool = ctx.previous_pass.data[(test_x_c) + (test_y_n1) * ctx.w] & WALL_MASK != 0
			var w: bool = ctx.previous_pass.data[(test_x_n1) + (test_y_c) * ctx.w] & WALL_MASK != 0
			if accept_90_deg_angles && s:	retval |= int(WallFace.FE_S)
			if !s && w:						retval |= int(WallFace.FS_W)
		WallFace.FS_W:
			var test_x_p1: int = clamp(ctx.lx + (offset_x+1), 0, ctx.w - 1)
			var test_y_n1: int = clamp(ctx.ly + (offset_y-1), 0, ctx.h - 1)
			var s: bool = ctx.previous_pass.data[(test_x_c) + (test_y_n1) * ctx.w] & WALL_MASK != 0
			var e: bool = ctx.previous_pass.data[(test_x_p1) + (test_y_c) * ctx.w] & WALL_MASK != 0
			if accept_90_deg_angles && s:	retval |= int(WallFace.FW_S)
			if !s && e:						retval |= int(WallFace.FS_E)
		WallFace.FW_N:
			var test_x_n1: int = clamp(ctx.lx + (offset_x-1), 0, ctx.w - 1)
			var test_y_n1: int = clamp(ctx.ly + (offset_y-1), 0, ctx.h - 1)
			var w: bool = ctx.previous_pass.data[(test_x_n1) + (test_y_c) * ctx.w] & WALL_MASK != 0
			var s: bool = ctx.previous_pass.data[(test_x_c) + (test_y_n1) * ctx.w] & WALL_MASK != 0
			if accept_90_deg_angles && w:	retval |= int(WallFace.FN_W)
			if !w && s:						retval |= int(WallFace.FW_S)
		WallFace.FE_N:
			var test_x_p1: int = clamp(ctx.lx + (offset_x+1), 0, ctx.w - 1)
			var test_y_n1: int = clamp(ctx.ly + (offset_y-1), 0, ctx.h - 1)
			var e: bool = ctx.previous_pass.data[(test_x_p1) + (test_y_c) * ctx.w] & WALL_MASK != 0
			var s: bool = ctx.previous_pass.data[(test_x_c) + (test_y_n1) * ctx.w] & WALL_MASK != 0
			if accept_90_deg_angles && e:	retval |= int(WallFace.FN_E)
			if !e && s:						retval |= int(WallFace.FE_S)
		WallFace.FW_S:
			var test_x_n1: int = clamp(ctx.lx + (offset_x-1), 0, ctx.w - 1)
			var test_y_p1: int = clamp(ctx.ly + (offset_y+1), 0, ctx.h - 1)
			var n: bool = ctx.previous_pass.data[(test_x_c) + (test_y_p1) * ctx.w] & WALL_MASK != 0
			var w: bool = ctx.previous_pass.data[(test_x_n1) + (test_y_c) * ctx.w] & WALL_MASK != 0
			if accept_90_deg_angles && w:	retval |= int(WallFace.FS_W)
			if !w && n:						retval |= int(WallFace.FW_N)
		WallFace.FE_S:
			var test_x_p1: int = clamp(ctx.lx + (offset_x+1), 0, ctx.w - 1)
			var test_y_p1: int = clamp(ctx.ly + (offset_y+1), 0, ctx.h - 1)
			var n: bool = ctx.previous_pass.data[(test_x_c) + (test_y_p1) * ctx.w] & WALL_MASK != 0
			var e: bool = ctx.previous_pass.data[(test_x_p1) + (test_y_c) * ctx.w] & WALL_MASK != 0
			if accept_90_deg_angles && e:	retval |= int(WallFace.FS_E)
			if !e && n:						retval |= int(WallFace.FE_N)
	
	return retval

func _get_neighbor_offset_for_face(face: WallFace, offset_x: int, offset_y: int) -> Vector2i:
	match face:
		WallFace.FW_N:	return Vector2i(offset_x, offset_y - 1)
		WallFace.FE_N:	return Vector2i(offset_x, offset_y - 1)
		WallFace.FW_S:	return Vector2i(offset_x, offset_y + 1)
		WallFace.FE_S:	return Vector2i(offset_x, offset_y + 1)
		WallFace.FN_E:	return Vector2i(offset_x + 1, offset_y)
		WallFace.FS_E:	return Vector2i(offset_x + 1, offset_y)
		WallFace.FN_W:	return Vector2i(offset_x - 1, offset_y)
		WallFace.FS_W:	return Vector2i(offset_x - 1, offset_y)
	return Vector2i(offset_x, offset_y)

static func _get_linked_face(face: WallFace) -> WallFace:
	match face:
		WallFace.FW_N:	return WallFace.FW_S
		WallFace.FE_N:	return WallFace.FE_S
		WallFace.FW_S:	return WallFace.FW_N
		WallFace.FE_S:	return WallFace.FE_N
		WallFace.FN_E:	return WallFace.FN_W
		WallFace.FS_E:	return WallFace.FS_W
		WallFace.FN_W:	return WallFace.FN_E
		WallFace.FS_W:	return WallFace.FS_E
	return face
	
func _get_connected_walls_at_offset(ctx: Context, face: WallFace, offset_x: int, offset_y: int, accept_90_deg_angles: bool, include_self: bool = false, limit: int = 50) -> Array[Vector3i]:
	var connected: Dictionary = {} # (index_x, index_y, WallFace), bool
	var visited: Dictionary = {} # (index_x, index_y, WallFace), bool
	
	var stack: Array = [[face, offset_x, offset_y, limit]]
	
	while stack.size() > 0:
		var current: Array = stack.pop_back()
		var curr_face: WallFace = current[0]
		var curr_x: int = current[1]
		var curr_y: int = current[2]
		var curr_limit: int = current[3]
		
		if curr_limit <= 0:
			continue
			
		var position := Vector3i(curr_x, curr_y, int(curr_face))
		if visited.has(position):
			continue
		visited[position] = true
		
		if !_has_wall_face_at_offset(ctx, curr_face, curr_x, curr_y):
			continue
			
		connected[position] = true
		
		var attached_faces: int = _get_attached_faces_at_offset(ctx, curr_face, curr_x, curr_y, accept_90_deg_angles, true)
		
		for face_it in all_wall_faces:
			var attached_face: int = face_it & attached_faces
			if attached_face == 0:
				continue
			var next_offset := _get_neighbor_offset_for_face(attached_face, curr_x, curr_y)
			var linked_face: WallFace = _get_linked_face(attached_face)
			stack.push_back([linked_face, next_offset.x, next_offset.y, curr_limit - 1])

	if !include_self:
		connected.erase(Vector3i(offset_x, offset_y, int(face)))
	
	var retval: Array[Vector3i] = Array(connected.keys(), TYPE_VECTOR3I, &"", null)
	retval.sort()
	return retval

enum WallContinuation {
	NONE = 0,
	LEFT = 1,
	RIGHT = 2,
	UP = 1,
	DOWN = 2,
	BOTH = LEFT | RIGHT,
}

func _are_horizontal_walls_connected(ctx: Context, side1_index: Vector2i, side1_face: WallFace, side2_index: Vector2i, side2_face: WallFace) -> bool:
	var side1_offset: Vector2i = side1_index - Vector2i(ctx.x, ctx.y)
	var side2_offset: Vector2i = side2_index - Vector2i(ctx.x, ctx.y)
	if not _has_wall_face_at_offset(ctx, side1_face, side1_offset.x, side1_offset.y):
		return false
	if not _has_wall_face_at_offset(ctx, side2_face, side2_offset.x, side2_offset.y):
		return false
	if side1_index == side2_index:
		if side1_face == WallFace.FS_E && _is_wall_at_offset(ctx, side1_offset.x, side1_offset.y + 1):
			return false
		if side1_face == WallFace.FN_E && _is_wall_at_offset(ctx, side1_offset.x, side1_offset.y - 1):
			return false
	return true

func _are_vertical_walls_connected(ctx: Context, side1_index: Vector2i, side1_face: WallFace, side2_index: Vector2i, side2_face: WallFace) -> bool:
	var side1_offset: Vector2i = side1_index - Vector2i(ctx.x, ctx.y)
	var side2_offset: Vector2i = side2_index - Vector2i(ctx.x, ctx.y)
	if not _has_wall_face_at_offset(ctx, side1_face, side1_offset.x, side1_offset.y):
		return false
	if not _has_wall_face_at_offset(ctx, side2_face, side2_offset.x, side2_offset.y):
		return false
	
	if side1_index == side2_index: # possible intersection
		if side1_face == WallFace.FE_N && _is_wall_at_offset(ctx, side1_offset.x + 1, side1_offset.y): # check east facing
			return false
		if side1_face == WallFace.FW_N && _is_wall_at_offset(ctx, side1_offset.x - 1, side1_offset.y): # check west facing
			return false
	return true
	
#               FW_N | FE_N
#  FN_W    FN_W/FW_N | FE_N/FN_E   FN_E
#  ------------------+-------------------
#  FS_W    FS_W/FW_S | FE_S/FS_E   FS_E
#               FW_S | FE_S

func _get_wall_face_hash(ctx: Context, face: WallFace, limit: int = 100) -> int:
	if not _has_wall_face_at_offset(ctx, face, 0, 0):
		return 0

	var min_x := 0
	var max_x := 0
	var min_y := 0
	var max_y := 0
	
	var hash_result: int = 0
	match face:
		
		WallFace.FS_E, WallFace.FS_W, WallFace.FN_E, WallFace.FN_W:
			min_y = ctx.y * 2
			var initial_x: int = ctx.x * 2

			if face == WallFace.FS_E || face == WallFace.FN_E:
				initial_x += 1

			if face == WallFace.FS_E || face == WallFace.FS_W:
				min_y += 1

			max_y = min_y
			min_x = initial_x
			max_x = initial_x

			# Walk east (positive X).
			var current_x := initial_x

			var FW: WallFace = WallFace.FS_W if (face == WallFace.FS_E || face == WallFace.FS_W) else WallFace.FN_W
			var FE: WallFace = WallFace.FS_E if (face == WallFace.FS_E || face == WallFace.FS_W) else WallFace.FN_E

			for i in range(limit):
				var next_x := current_x + 1
				var x_index_c := floori(float(current_x) / 2.0)
				var x_index_n := floori(float(next_x) / 2.0)

				var x_face_c := FE if current_x & 1 else FW
				var x_face_n := FE if next_x & 1 else FW

				if not _are_horizontal_walls_connected(ctx, Vector2i(x_index_c, ctx.y), x_face_c, Vector2i(x_index_n, ctx.y), x_face_n):
					break

				max_x = next_x
				current_x = next_x

			# Walk west (negative X).
			current_x = initial_x

			for i in range(limit):
				var next_x := current_x - 1
				var x_index_c := floori(float(current_x) / 2.0)
				var x_index_n := floori(float(next_x) / 2.0)

				var x_face_c := FE if current_x & 1 else FW
				var x_face_n := FE if next_x & 1 else FW

				if not _are_horizontal_walls_connected(ctx, Vector2i(x_index_c, ctx.y), x_face_c, Vector2i(x_index_n, ctx.y), x_face_n):
					break

				min_x = next_x
				current_x = next_x

			hash_result = hash(Vector4i(min_x, max_x, min_y, max_y))
			
		WallFace.FE_N, WallFace.FE_S, WallFace.FW_N, WallFace.FW_S:
			# return 0
			min_x = ctx.x * 2
			var initial_y: int = ctx.y * 2
			if face == WallFace.FE_S || face == WallFace.FW_S:
				initial_y += 1
			if face == WallFace.FE_S || face == WallFace.FE_N:
				min_x += 1
			
			max_x = min_x
			min_y = initial_y
			max_y = initial_y
			# Walk south (positive Y).
			var current_y := initial_y
			var FS: WallFace = WallFace.FE_S if (face == WallFace.FE_N || face == WallFace.FE_S) else WallFace.FW_S
			var FN: WallFace = WallFace.FE_N if (face == WallFace.FE_N || face == WallFace.FE_S) else WallFace.FW_N
			for i in range(limit):
				var next_y := current_y + 1
				var y_index_c := floori(float(current_y) / 2.0)
				var y_index_n := floori(float(next_y) / 2.0)
				var y_face_c := FS if current_y & 1 else FN
				var y_face_n := FS if next_y & 1 else FN
				
				if not _are_vertical_walls_connected(ctx, Vector2i(ctx.x, y_index_c), y_face_c, Vector2i(ctx.x, y_index_n), y_face_n):
					break
				max_y = next_y
				current_y = next_y
			# Walk north (negative Y).
			current_y = initial_y

			for i in range(limit):
				var next_y := current_y - 1
				var y_index_c := floori(float(current_y) / 2.0)
				var y_index_n := floori(float(next_y) / 2.0)
				var y_face_c := FS if current_y & 1 else FN
				var y_face_n := FS if next_y & 1 else FN
				if not _are_vertical_walls_connected(ctx, Vector2i(ctx.x, y_index_c), y_face_c, Vector2i(ctx.x, y_index_n), y_face_n):
					break
				min_y = next_y
				current_y = next_y
	
			hash_result = hash(Vector4i(min_x, max_x, min_y, max_y))
			#if ctx.x == 6 && initial_y >= 145 && initial_y <= 151:
			#	print("x:6, y:75, initial_y: " + str(initial_y) + " hash: " + str(hash))
				

	return hash_result

func _get_wall_section_hash(ctx: Context, limit: int = 50) -> int:
	var direction: Vector2i = _get_wall_direction(ctx)
	if direction == Vector2i(0, 0):
		return 0
	
	var hash_vec: Vector4i = Vector4i(0, 0, 0, 0)
	if direction.y == 0:
		var max_x: int = 0
		var min_x: int = 0
		for x in range(0, limit):
			var next_direction: Vector2i = _get_wall_direction_at_offset(ctx, x, 0)
			max_x = x
			if next_direction != direction:
				break
		for x in range(0, limit):
			var next_direction: Vector2i = _get_wall_direction_at_offset(ctx, -x, 0)
			min_x = -x
			if next_direction != direction:
				break
		hash_vec = Vector4i(min_x + ctx.x, ctx.y, max_x + ctx.x, ctx.y)
		
	if direction.x == 0:
		var max_y: int = 0
		var min_y: int = 0
		for y in range(0, limit):
			var next_direction: Vector2i = _get_wall_direction_at_offset(ctx, 0, y)
			max_y = y
			if next_direction != direction:
				break
		for y in range(0, limit):
			var next_direction: Vector2i = _get_wall_direction_at_offset(ctx, 0, -y)
			min_y = -y
			if next_direction != direction:
				break
		hash_vec = Vector4i(ctx.x, min_y + ctx.y, ctx.x, max_y + ctx.y)
	return hash(hash_vec)
	

func _get_wall_length(_pp: PreviousPass, ctx: Context, limit: int = 10, offset_x: int = 0, offset_y: int = 0, check_diagonal: bool = true, visited: Dictionary = {}) -> int:
	var stack: Array = [[offset_x, offset_y]]
	var count := 0
	
	while stack.size() > 0 && count < limit:
		var curr: Array = stack.pop_back()
		var curr_x: int = curr[0]
		var curr_y: int = curr[1]
		
		var key := Vector2i(curr_x, curr_y)
		if visited.has(key):
			continue
		visited[key] = true
		
		if !_is_wall_at_offset(ctx, curr_x, curr_y):
			continue
			
		count += 1
		if count >= limit:
			break
			
		# Push neighbors to stack
		stack.push_back([curr_x + 1, curr_y])
		stack.push_back([curr_x - 1, curr_y])
		stack.push_back([curr_x, curr_y + 1])
		stack.push_back([curr_x, curr_y - 1])
		
		if check_diagonal:
			stack.push_back([curr_x + 1, curr_y - 1])
			stack.push_back([curr_x - 1, curr_y - 1])
			stack.push_back([curr_x + 1, curr_y + 1])
			stack.push_back([curr_x - 1, curr_y + 1])
			
	return count

func _is_junction(ctx: Context) -> bool:
	var pp: PreviousPass = ctx.previous_pass
	return pp.wall_c && ((pp.wall_n || pp.wall_s) && (pp.wall_w || pp.wall_e))

func _is_junction_at_offset(ctx: Context, offset_x: int, offset_y: int) -> bool:
	var c: bool = _is_wall_at_offset(ctx, offset_x, offset_y)
	var n: bool = _is_wall_at_offset(ctx, offset_x, offset_y - 1)
	var s: bool = _is_wall_at_offset(ctx, offset_x, offset_y + 1)
	var e: bool = _is_wall_at_offset(ctx, offset_x + 1, offset_y)
	var w: bool = _is_wall_at_offset(ctx, offset_x - 1, offset_y)
	return c && ((n || s) && (w || e))

func _connect_lobes(ctx: Context, current_pixel: Pixel) -> Pixel:
	var pp: PreviousPass = ctx.previous_pass
	var pixel: Pixel = current_pixel
	if (pixel & TILE_MASK) == Pixel.TILE_WALL:
		if pp.wall_n:
			pixel = with_flag(pixel, Pixel.FLAG_WALL_LOBE_N)
		if pp.wall_s:
			pixel = with_flag(pixel, Pixel.FLAG_WALL_LOBE_S)
		if pp.wall_e:
			pixel = with_flag(pixel, Pixel.FLAG_WALL_LOBE_E)
		if pp.wall_w:
			pixel = with_flag(pixel, Pixel.FLAG_WALL_LOBE_W)
	return pixel

func _handle_walltypes(ctx: Context, current_pixel: Pixel) -> Pixel:
	var pixel: Pixel = current_pixel
	
	if (pixel & TILE_MASK) == Pixel.TILE_WALL:
		for wall_face in all_wall_faces:
			var face_hash: int = _get_wall_face_hash(ctx, wall_face)
			if face_hash != 0:
				var add_line: bool = _random_with_seed(hash([face_hash, "line"])) > 0.7
				var add_skirt: bool = _random_with_seed(hash([face_hash, "skirt"])) > 0.7
				if add_line:
					pixel = with_flag(pixel, _face_to_flag_wall_line(wall_face))
				if add_skirt:
					pixel = with_flag(pixel, _face_to_flag_wall_skirt(wall_face))
		
	return pixel


func _find_distance_to_deadend(pp: PreviousPass, ctx: Context, limit: int = 10, offset_x: int = 0, offset_y: int = 0, visited: Dictionary = {}) -> int:
	var stack: Array = [[offset_x, offset_y, 0]] # [x, y, distance]
	var min_dist: int = -1
	
	while stack.size() > 0:
		var curr: Array = stack.pop_back()
		var curr_x: int = curr[0]
		var curr_y: int = curr[1]
		var curr_dist: int = curr[2]
		
		if curr_dist >= limit:
			continue
			
		var key := Vector2i(curr_x, curr_y)
		if visited.has(key) && visited[key] <= curr_dist:
			continue
		visited[key] = curr_dist
		
		var c: bool = is_wall(ctx.get_at_offset(pp.data, curr_x, curr_y))
		if !c:
			continue
			
		var n: bool = is_wall(ctx.get_at_offset(pp.data, curr_x, curr_y - 1))
		var s: bool = is_wall(ctx.get_at_offset(pp.data, curr_x, curr_y + 1))
		var e: bool = is_wall(ctx.get_at_offset(pp.data, curr_x + 1, curr_y))
		var w: bool = is_wall(ctx.get_at_offset(pp.data, curr_x - 1, curr_y))
		
		var is_junction: bool = (n || s) && (e || w)
		if is_junction:
			continue
			
		var is_dead_end: bool = (int(n) + int(s) + int(e) + int(w)) == 1
		if is_dead_end:
			if min_dist == -1 || curr_dist < min_dist:
				min_dist = curr_dist
		else:
			if n: stack.push_back([curr_x, curr_y - 1, curr_dist + 1])
			if s: stack.push_back([curr_x, curr_y + 1, curr_dist + 1])
			if e: stack.push_back([curr_x + 1, curr_y, curr_dist + 1])
			if w: stack.push_back([curr_x - 1, curr_y, curr_dist + 1])
			
	return min_dist

func _find_distance_to_junction(pp: PreviousPass, ctx: Context, limit: int = 10, offset_x: int = 0, offset_y: int = 0, visited: Dictionary = {}) -> int:
	if limit <= 0:
		return -1
	var key := Vector2i(offset_x, offset_y)
	if visited.has(key):
		return -1
	visited[key] = true
	var c: bool = is_wall(ctx.get_at_offset(pp.data, offset_x, offset_y))
	if !c:
		return -1
	var n: bool = is_wall(ctx.get_at_offset(pp.data, offset_x, offset_y - 1))
	var s: bool = is_wall(ctx.get_at_offset(pp.data, offset_x, offset_y + 1))
	var e: bool = is_wall(ctx.get_at_offset(pp.data, offset_x + 1, offset_y))
	var w: bool = is_wall(ctx.get_at_offset(pp.data, offset_x - 1, offset_y))
	var is_junction: bool = (n || s) && (e || w)
	if is_junction:
		return 0
	var result: int = -1
	if n:	result = max(result, _find_distance_to_junction(pp, ctx, limit-1, offset_x, offset_y - 1, visited))
	if s:	result = max(result, _find_distance_to_junction(pp, ctx, limit-1, offset_x, offset_y + 1, visited))
	if e:	result = max(result, _find_distance_to_junction(pp, ctx, limit-1, offset_x + 1, offset_y, visited))
	if w:	result = max(result, _find_distance_to_junction(pp, ctx, limit-1, offset_x - 1, offset_y, visited))
	if result >= 0:
		return result + 1
	return -1

func _is_wall_length_greater_then(pp: PreviousPass, ctx: Context, threshold: int, offset_x: int = 0, offset_y: int = 0, check_diagonal: bool = true) -> bool:
	if pp.wall_c && _get_wall_length(pp, ctx, threshold+1, offset_x, offset_y, check_diagonal) > threshold:
		return true
	return false

func _is_wall_length_lesser_then(pp: PreviousPass, ctx: Context, threshold: int, offset_x: int = 0, offset_y: int = 0, check_diagonal: bool = true) -> bool:
	if !pp.wall_c:
		return true
	return _get_wall_length(pp, ctx, threshold+1, offset_x, offset_y, check_diagonal) < threshold

class Section:
	var x: int
	var y: int
	var w: int
	var h: int
	var data: PackedInt64Array = []
	
	func set_pixel(global_x: int, global_y: int, tile_type: Pixel) -> void:
		data[(global_x - x) + (global_y - y) * w] = tile_type;
		
	func get_pixel(global_x: int, global_y: int) -> Pixel:
		return data[(global_x - x) + (global_y - y) * w] as Pixel;

	func get_pixel_clamped(global_x: int, global_y: int) -> Pixel:
		return data[clamp(global_x - x, 0, w-1) + clamp(global_y - y, 0, h-1) * w] as Pixel;
	
	func _init(x0: int, y0: int, x1: int, y1: int) -> void:
		var size: int = (x1-x0) * (y1-y0)
		x = x0;
		y = y0;
		w = x1-x0;
		h = y1-y0;
		data.resize(size);

class PreviousPass:
	var data: PackedInt64Array
	
	var pixel_c: Pixel = Pixel.NONE
	var tile_c: Pixel = Pixel.NONE
	var biome_c: Pixel = Pixel.NONE
	var pixel_n: Pixel
	var pixel_s: Pixel
	var pixel_e: Pixel
	var pixel_w: Pixel
	var wall_c: bool
	var wall_n: bool
	var wall_s: bool
	var wall_e: bool
	var wall_w: bool

	func with_tile(tile: Pixel) -> Pixel:
		if tile & TILE_MASK as Pixel != tile:
			push_error("argument given to 'with_tile' MUST be a tile")
			return no_change()
		#return (biome_c as int | tile as int) as Pixel
		
		#return (tile_c | (tile as int)) as Pixel
		return ((pixel_c & ~TILE_MASK) | (tile as int)) as Pixel

	func with_biome(biome: Pixel) -> Pixel:
		if biome & BIOME_MASK as Pixel != biome:
			push_error("argument given to 'with_biome' MUST be a biome")
			return no_change()
		# return (tile_c as int | biome as int) as Pixel
		return ((pixel_c & ~BIOME_MASK) | (biome as int)) as Pixel

	func with_prop(prop: Pixel) -> Pixel:
		if prop & PROP_MASK as Pixel != prop:
			push_error("argument given to 'with_prop' MUST be a prop value")
			return no_change()
		return ((pixel_c & ~PROP_MASK) | (prop as int)) as Pixel
		
	func no_change() -> Pixel:
		return pixel_c

	func update(ctx: Context) -> void:
		pixel_c = data[ctx.lx + ctx.ly * ctx.w] as Pixel
		biome_c = (pixel_c & BIOME_MASK) as Pixel
		tile_c = (pixel_c & TILE_MASK) as Pixel

		pixel_n  = data[ctx.lx + (ctx.ly - 1) * ctx.w]
		pixel_s  = data[ctx.lx + (ctx.ly + 1) * ctx.w]
		pixel_e  = data[(ctx.lx + 1) + ctx.ly * ctx.w]
		pixel_w  = data[(ctx.lx - 1) + ctx.ly * ctx.w]
		
		wall_c = pixel_c & WALL_MASK != 0
		wall_n = pixel_n & WALL_MASK != 0
		wall_s = pixel_s & WALL_MASK != 0
		wall_e = pixel_e & WALL_MASK != 0
		wall_w = pixel_w & WALL_MASK != 0

	func _init() -> void:
		pass;
	

class Context:
	var x: int
	var y: int
	var lx: int
	var ly: int
	var start_x: int
	var start_y: int
	var w: int
	var h: int
	var x_flt: float
	var y_flt: float
	var previous_pass: PreviousPass;
	var pass_cache: Dictionary; # store anything here. sort of a way to communication between pixels
	
	func get_at(pass_data: PackedInt64Array) -> Pixel:
		return pass_data[lx + ly * w] as Pixel
	
	func get_at_offset(pass_data: PackedInt64Array, offset_x: int, offset_y: int) -> Pixel:
		var test_x: int = clamp(lx + offset_x, 0, w - 1)
		var test_y: int = clamp(ly + offset_y, 0, h - 1)
		return pass_data[test_x + test_y * w] as Pixel
	
	func random() -> float:
		var seed_value: int = hash(Vector2i(int(x), int(y)))
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.seed = seed_value
		return rng.randf()
	
	
#	func with_biome(pixel: Pixel) -> Pixel:
#		tile = TileUtils.remove_biome(pixel)
#		return tile | TileUtils.get_biome(previous_pass.pixel_c) as Pixel

# Skirt flags share numeric values with the floor/arch flags in the Pixel enum, so looking a name up by value
# (Pixel.keys()[Pixel.values().find(flag)]) returns the wrong name and silently drops those skirts from the map image.
# An explicit flag -> name table avoids that ambiguity.
const WALL_EDGE_FLAG_NAMES: Dictionary = {
	Pixel.FLAG_WALL_SKIRT_FN_E: "FLAG_WALL_SKIRT_FN_E", Pixel.FLAG_WALL_SKIRT_FS_E: "FLAG_WALL_SKIRT_FS_E",
	Pixel.FLAG_WALL_SKIRT_FN_W: "FLAG_WALL_SKIRT_FN_W", Pixel.FLAG_WALL_SKIRT_FS_W: "FLAG_WALL_SKIRT_FS_W",
	Pixel.FLAG_WALL_SKIRT_FE_N: "FLAG_WALL_SKIRT_FE_N", Pixel.FLAG_WALL_SKIRT_FW_N: "FLAG_WALL_SKIRT_FW_N",
	Pixel.FLAG_WALL_SKIRT_FE_S: "FLAG_WALL_SKIRT_FE_S", Pixel.FLAG_WALL_SKIRT_FW_S: "FLAG_WALL_SKIRT_FW_S",
	Pixel.FLAG_WALL_LINE_FN_E: "FLAG_WALL_LINE_FN_E", Pixel.FLAG_WALL_LINE_FS_E: "FLAG_WALL_LINE_FS_E",
	Pixel.FLAG_WALL_LINE_FN_W: "FLAG_WALL_LINE_FN_W", Pixel.FLAG_WALL_LINE_FS_W: "FLAG_WALL_LINE_FS_W",
	Pixel.FLAG_WALL_LINE_FE_N: "FLAG_WALL_LINE_FE_N", Pixel.FLAG_WALL_LINE_FW_N: "FLAG_WALL_LINE_FW_N",
	Pixel.FLAG_WALL_LINE_FE_S: "FLAG_WALL_LINE_FE_S", Pixel.FLAG_WALL_LINE_FW_S: "FLAG_WALL_LINE_FW_S",
}

func _flag_strings_contains(flags: Array[String], text: String) -> bool:
	for flag_str: String in flags:
		if flag_str.contains(text):
			return true
	return false

func _set_wall_edge_pixel(image: Image, flags: Array[String], x: int, y: int) -> void:
	var color_with_line: Color = Color(0.0, 0.0, 1.0, 1.0) # pink
	var color_with_skirt: Color = Color(1.0, 0.0, 0.0, 1.0) # pink
	var color_with_line_and_skirt: Color = Color(1.0, 0.0, 1.0, 1.0) # pink
	var has_line: bool = _flag_strings_contains(flags, "_LINE_")
	var has_skirt: bool = _flag_strings_contains(flags, "_SKIRT_")
	if !has_line && !has_skirt:
		return
	if has_line && has_skirt:
		image.set_pixel(x, y, color_with_line_and_skirt)
	if has_line && !has_skirt:
		image.set_pixel(x, y, color_with_line)
	if !has_line && has_skirt:
		image.set_pixel(x, y, color_with_skirt)

# origin_x / origin_y let the debug render cover regions that do not start at [0, 0] (e.g. negative
# coordinates); the image itself always starts at its own top-left, so only the map lookup is shifted.
func generate_map_image(width: int, height: int, margin: int = 8, origin_x: int = 0, origin_y: int = 0) -> Image:
	var image: Image = Image.create(width * 6, height * 6, false, Image.FORMAT_RGB8)
		
	var map: Section = generate_map(origin_x, origin_y, origin_x + width, origin_y + height, margin);
	for y in range(0, height):
		for x in range(0, width):
			var pixel: Pixel = map.get_pixel(origin_x + x, origin_y + y)
			var color_biome: Color = TileUtils.to_color((pixel & BIOME_MASK) | Pixel.TILE_EMPTY)
			var color: Color = TileUtils.to_color(pixel)
			
			for dy in range(6):
				for dx in range(6):
					image.set_pixel(x * 6 + dx, y * 6 + dy, color_biome)

			if (pixel & WALL_MASK) == Pixel.TILE_ARCH:
				for dy in range(1,5):
					for dx in range(1,5):
						image.set_pixel(x * 6 + dx, y * 6 + dy, color)
				if !has_flag(pixel, Pixel.FLAG_ARCH_MIRROR) && !has_flag(pixel, Pixel.FLAG_ARCH_ROT_TO_E):
					for dx in range(1,5): image.set_pixel(x * 6 + dx, y * 6 + 5, color)
					for dx in range(1,5): for dy in range(0,5): image.set_pixel(x * 6 + dx, y * 6 + dy, color.darkened((float(dy)/5.0) * 0.5))
				if has_flag(pixel, Pixel.FLAG_ARCH_MIRROR) && !has_flag(pixel, Pixel.FLAG_ARCH_ROT_TO_E):
					for dx in range(1,5): image.set_pixel(x * 6 + dx, y * 6 + 0, color)
					for dx in range(1,5): for dy in range(1,6): image.set_pixel(x * 6 + dx, y * 6 + dy, color.darkened((float(6.0-dy)/5.0) * 0.5))
				if !has_flag(pixel, Pixel.FLAG_ARCH_MIRROR) && has_flag(pixel, Pixel.FLAG_ARCH_ROT_TO_E):
					for dy in range(1,5): image.set_pixel(x * 6 + 5, y * 6 + dy, color)
					for dy in range(1,5): for dx in range(0,5): image.set_pixel(x * 6 + dx, y * 6 + dy, color.darkened((float(dx)/5.0) * 0.5))
				if has_flag(pixel, Pixel.FLAG_ARCH_MIRROR) && has_flag(pixel, Pixel.FLAG_ARCH_ROT_TO_E):
					for dy in range(1,5): image.set_pixel(x * 6 + 0, y * 6 + dy, color)
					for dy in range(1,5): for dx in range(1,6): image.set_pixel(x * 6 + dx, y * 6 + dy, color.darkened((float(6.0-dx)/5.0) * 0.5))
				
			elif (pixel & WALL_MASK) == Pixel.TILE_WALL:
				#var _color_with_line: Color = Color(0.0, 0.0, 1.0, 1.0) # pink
				#var _color_with_skirt: Color = Color(1.0, 0.0, 0.0, 1.0) # pink
				#var _color_with_line_and_skirt: Color = Color(1.0, 0.0, 1.0, 1.0) # pink
				
				# Directions based on last 3 chars: N_E, S_E, N_W, S_W, E_N, W_N, E_S, W_S
				# Also check for N, S, E, W if they were to be added
				
				var flags_n_e: Array[String]
				var flags_s_e: Array[String]
				var flags_n_w: Array[String]
				var flags_s_w: Array[String]
				var flags_e_n: Array[String]
				var flags_w_n: Array[String]
				var flags_e_s: Array[String]
				var flags_w_s: Array[String]

				for flag: Pixel in WALL_EDGE_FLAG_NAMES:
					if has_flag(pixel, flag):
						var flag_name: String = WALL_EDGE_FLAG_NAMES[flag]
						var suffix: String = flag_name.right(3)
						match suffix:
							"N_E": flags_n_e.append(flag_name)
							"S_E": flags_s_e.append(flag_name)
							"N_W": flags_n_w.append(flag_name)
							"S_W": flags_s_w.append(flag_name)
							"E_N": flags_e_n.append(flag_name)
							"W_N": flags_w_n.append(flag_name)
							"E_S": flags_e_s.append(flag_name)
							"W_S": flags_w_s.append(flag_name)
				
				for dx in range(3,6): _set_wall_edge_pixel(image, flags_n_e, x * 6 + dx, y * 6 + 1) #N_E
				for dx in range(3,6): _set_wall_edge_pixel(image, flags_s_e, x * 6 + dx, y * 6 + 4) #S_E
				for dx in range(0,3): _set_wall_edge_pixel(image, flags_n_w, x * 6 + dx, y * 6 + 1) #N_W
				for dx in range(0,3): _set_wall_edge_pixel(image, flags_s_w, x * 6 + dx, y * 6 + 4) #S_W
				for dy in range(0,3): _set_wall_edge_pixel(image, flags_e_n, x * 6 + 4, y * 6 + dy) #E_N
				for dy in range(0,3): _set_wall_edge_pixel(image, flags_w_n, x * 6 + 1, y * 6 + dy) #W_N
				for dy in range(3,6): _set_wall_edge_pixel(image, flags_e_s, x * 6 + 4, y * 6 + dy) #E_S
				for dy in range(3,6): _set_wall_edge_pixel(image, flags_w_s, x * 6 + 1, y * 6 + dy) #W_S
				
				
				for dy in range(2,4):
					for dx in range(2,4):
						image.set_pixel(x * 6 + dx, y * 6 + dy, color)
				if has_flag(pixel, Pixel.FLAG_WALL_LOBE_N):
					for dy in range(0,2): for dx in range(2,4): image.set_pixel(x * 6 + dx, y * 6 + dy, color)
				if has_flag(pixel, Pixel.FLAG_WALL_LOBE_S):
					for dy in range(4,6): for dx in range(2,4): image.set_pixel(x * 6 + dx, y * 6 + dy, color)
				if has_flag(pixel, Pixel.FLAG_WALL_LOBE_E):
					for dy in range(2,4): for dx in range(4,6): image.set_pixel(x * 6 + dx, y * 6 + dy, color)
				if has_flag(pixel, Pixel.FLAG_WALL_LOBE_W):
					for dy in range(2,4): for dx in range(0,2): image.set_pixel(x * 6 + dx, y * 6 + dy, color)
			
			elif has_flag(pixel, Pixel.FLAG_FLOOR_HOLE) && is_empty_floor(pixel):
				for dy in range(6):
					for dx in range(6):
						image.set_pixel(x * 6 + dx, y * 6 + dy, Color.BLACK)
				if has_flag(pixel, Pixel.FLAG_FLOOR_ROT_90) && has_flag(pixel, Pixel.FLAG_FLOOR_MIRROR):
					for dy in range(6): image.set_pixel(x * 6 + 5, y * 6 + dy, color)
					for dx in range(6): image.set_pixel(x * 6 + dx, y * 6 + 5, color)
				if has_flag(pixel, Pixel.FLAG_FLOOR_ROT_90) && !has_flag(pixel, Pixel.FLAG_FLOOR_MIRROR):
					for dy in range(6): image.set_pixel(x * 6 + 5, y * 6 + dy, color)
					for dx in range(6): image.set_pixel(x * 6 + dx, y * 6 + 0, color)
				if !has_flag(pixel, Pixel.FLAG_FLOOR_ROT_90) && has_flag(pixel, Pixel.FLAG_FLOOR_MIRROR):
					for dy in range(6): image.set_pixel(x * 6 + 0, y * 6 + dy, color)
					for dx in range(6): image.set_pixel(x * 6 + dx, y * 6 + 5, color)
				if !has_flag(pixel, Pixel.FLAG_FLOOR_ROT_90) && !has_flag(pixel, Pixel.FLAG_FLOOR_MIRROR):
					for dy in range(6): image.set_pixel(x * 6 + 0, y * 6 + dy, color)
					for dx in range(6): image.set_pixel(x * 6 + dx, y * 6 + 0, color)
				
			else:
				for dy in range(6):
					for dx in range(6):
						image.set_pixel(x * 6 + dx, y * 6 + dy, color)

	
	return image;

func generate_biome_image(width: int, height: int, margin: int) -> Image:
	var image: Image = Image.create(width, height, false, Image.FORMAT_RGB8)
		
	var map: Section = generate_map(0, 0, width, height, margin);
	for y in range(0, height):
		for x in range(0, width):
			image.set_pixel(x, y, TileUtils.to_color(map.get_pixel(x, y)))
	
	return image;
	

func generate_map(x0: int, y0: int, x1: int, y1: int, margin: int = 8) -> Section:
	var retval: Section = Section.new(x0, y0, x1, y1)
	if margin > 0:
		var expanded: Section = Section.new(x0 - margin, y0 - margin, x1 + margin, y1 + margin)
		_run_mapshader(expanded)
		
		for y in range(y0, y1):
			for x in range(x0, x1):
				retval.set_pixel(x, y, expanded.get_pixel(x, y))
	else:
		_run_mapshader(retval)
	return retval

# Promise executors run synchronously on the calling thread, so the previous version blocked the main
# thread (= stutter). The work now goes to the WorkerThreadPool and the promise is resolved with
# call_deferred, so callbacks run on the main thread where touching the scene tree is safe.
# generate_map holds no member state, so several of these may run at the same time.
func generate_map_async(x0: int, y0: int, x1: int, y1: int, margin: int = 8) -> Promise:
	var prom: Promise = Promise.new_promise(func(resolve: Callable, _reject: Callable, _on_cancel: Callable) -> void:
		WorkerThreadPool.add_task(func() -> void:
			var result: Section = generate_map(x0, y0, x1, y1, margin)
			resolve.call_deferred(result)
		)
	)
	return prom

func _run_mapshader(section: Section) -> void:
	var size: int = section.w * section.h

	var pass_a: PackedInt64Array = []
	var pass_b: PackedInt64Array = []
	pass_a.resize(size)
	
	_run_pass(section.x, section.y, section.x + section.w, section.y + section.h, pass_b, 0, pass_a);
	#print("Pass: " + str(0))
	section.data = pass_b
	
	var was_valid := true
	var pass_index: int = 1
	while was_valid:
		if pass_index & 1 == 0:
			was_valid = _run_pass(section.x, section.y, section.x + section.w, section.y + section.h, pass_b, pass_index, pass_a);
			section.data = pass_b
		else:
			was_valid = _run_pass(section.x, section.y, section.x + section.w, section.y + section.h, pass_a, pass_index, pass_b);
			section.data = pass_a
		#print("Pass: " + str(pass_index))
		pass_index = pass_index+1

func _run_pass(x0: int, y0: int, x1: int, y1: int, target: PackedInt64Array, pass_index: int, previous_pass_array: PackedInt64Array) -> bool:
	print("Running pass: " + str(pass_index))
	var width: int = x1 - x0;
	var context: Context = Context.new()
	context.w = x1-x0;
	context.h = y1-y0;
	context.start_x = x0;
	context.start_y = y0;
	context.previous_pass = PreviousPass.new()
	context.previous_pass.data = previous_pass_array
	context.pass_cache = {}
	var all_pixels_set_to_count := true
		
	target.resize(context.w * context.h);
	for y in range(y0+1, y1-1):
		var ly: int = y - y0
		context.ly = ly
		context.y = y;
		context.y_flt = float(y);
		for x in range(x0+1, x1-1):
			var lx: int = x - x0
			var index := lx + ly * width
			context.x = x;
			context.lx = lx
			context.x_flt = float(x);
			context.previous_pass.update(context)
			var pixel: Pixel = _gen(pass_index, context);
			if pixel != Pixel.INVALID:
				target[index] = pixel;
				all_pixels_set_to_count = false
			else:
				target[index] = previous_pass_array[index]
	# print("all_pixels_set_to_count: " + str(all_pixels_set_to_count) + " for index: " + str(pass_index))
	return !all_pixels_set_to_count

func _gen_props(ctx: Context, prop_chances: PropChances) -> Pixel:
	var pp: PreviousPass = ctx.previous_pass
	if pp.tile_c != Pixel.TILE_EMPTY:
		return pp.no_change()
	
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(ctx.x, ctx.y, hash("props")))
	
	if rng.randf() < prop_chances.total_spawn_chance:
		var total_weight: float = 0.0
		for v: float in prop_chances.weights.values():
			total_weight += v
		
		if total_weight > 0.0:
			var rnd: float = rng.randf() * total_weight
			for prop: Pixel in prop_chances.weights:
				var weight: float = prop_chances.weights[prop]
				rnd -= weight
				if rnd < 0.0:
					return pp.with_prop(prop)
		
	return pp.no_change()

static func _face_to_flag_wall_skirt(face: WallFace) -> Pixel:
	match face:
		WallFace.FN_E: return Pixel.FLAG_WALL_SKIRT_FN_E
		WallFace.FS_E: return Pixel.FLAG_WALL_SKIRT_FS_E
		WallFace.FN_W: return Pixel.FLAG_WALL_SKIRT_FN_W
		WallFace.FS_W: return Pixel.FLAG_WALL_SKIRT_FS_W
		WallFace.FE_N: return Pixel.FLAG_WALL_SKIRT_FE_N
		WallFace.FW_N: return Pixel.FLAG_WALL_SKIRT_FW_N
		WallFace.FE_S: return Pixel.FLAG_WALL_SKIRT_FE_S
		WallFace.FW_S: return Pixel.FLAG_WALL_SKIRT_FW_S
	return Pixel.NONE

static func _face_to_flag_wall_line(face: WallFace) -> Pixel:
	match face:
		WallFace.FN_E: return Pixel.FLAG_WALL_LINE_FN_E
		WallFace.FS_E: return Pixel.FLAG_WALL_LINE_FS_E
		WallFace.FN_W: return Pixel.FLAG_WALL_LINE_FN_W
		WallFace.FS_W: return Pixel.FLAG_WALL_LINE_FS_W
		WallFace.FE_N: return Pixel.FLAG_WALL_LINE_FE_N
		WallFace.FW_N: return Pixel.FLAG_WALL_LINE_FW_N
		WallFace.FE_S: return Pixel.FLAG_WALL_LINE_FE_S
		WallFace.FW_S: return Pixel.FLAG_WALL_LINE_FW_S
	return Pixel.NONE

static func _random_with_seed(seed_val: Variant) -> float:
	var seed_value: int = hash(seed_val)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng.randf()
		
class TileUtils:
	static func get_biome(pixel: Pixel) -> Pixel:
		return pixel & BIOME_MASK as Pixel
	
	static func remove_biome(pixel: Pixel) -> Pixel:
		return pixel - get_biome(pixel) as Pixel
	
	
	static func to_color(pixel: Pixel) -> Color:
		#if true:
		#	return Color(float(pixel) / 255.0, float(pixel) / 255.0, float(pixel) / 255.0, 1.0)
		
		if pixel & PROP_MASK != 0:
			return Color(0.0, 1.0, 0.0, 1.0) # green
			
		match pixel:
			Pixel.BIOME_MESS    | Pixel.TILE_EMPTY:   return Color(0.587, 0.723, 1.0, 1.0)
			Pixel.BIOME_ROOMS   | Pixel.TILE_EMPTY:   return Color(0.739, 0.634, 1.0, 1.0)
			Pixel.BIOME_ARCHES  | Pixel.TILE_EMPTY:   return Color(1.0, 0.559, 0.567, 1.0)
			Pixel.BIOME_PILLARS | Pixel.TILE_EMPTY:   return Color(0.962, 0.576, 1.0, 1.0)
			Pixel.BIOME_HOLES   | Pixel.TILE_EMPTY:   return Color(0.336, 0.75, 1.0, 1.0)
		
		var tile : Pixel = pixel & TILE_MASK as Pixel
		if MapGenerator.is_empty_floor(pixel) && MapGenerator.has_flag(pixel, Pixel.FLAG_FLOOR_HOLE):
			if tile == Pixel.TILE_CEILING_LIGHT:						return Color(0.758, 0.0, 0.214, 1.0)
			elif tile == Pixel.TILE_CEILING_LIGHT_BLINKING:				return Color(0.987, 0.0, 0.0, 1.0)
			else: 														return Color(0.616, 0.0, 0.103, 1.0)
		if tile == Pixel.TILE_CEILING_LIGHT:							return Color(0,1,1)
		if tile == Pixel.TILE_CEILING_LIGHT_BLINKING:					return Color(0.0, 0.58, 0.614, 1.0)
		if tile == Pixel.TILE_WALL:
			if MapGenerator.has_flag(pixel, Pixel.FLAG_WALL_TOP_GAP):	return Color(0.393, 0.393, 0.393, 1.0)
			return Color(0,0,0)
		if tile == Pixel.TILE_ARCH:										return Color(0.622, 0.428, 0.0, 1.0)
		
		var h := fmod(absf(sin(float(pixel) * 12.9898) * 43758.5453), 1.0)
		return Color.from_hsv(h, 0.7, 1.0)
		
		# return Color(1,0,1)
