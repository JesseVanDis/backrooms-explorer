## [AI-DOC] Headless test script that runs the map generator and saves a 256x256 tile map preview (region [-128,-128] to [128,128]) image next to itself
## spec: docs/ai/systems/map_generation.md
## status: implemented

extends SceneTree

func _init() -> void:
	print("Starting MapGenerator test...")
	var gen_script: GDScript = load("res://scenes/lvl_0/map_generator.gd")
	if not gen_script:
		push_error("Failed to load map_generator.gd")
		quit(1)
		return

	var gen: MapGenerator = gen_script.new()
	var image: Image = gen.generate_map_image(256, 256, 8, -128, -128)
	# image.resize(image.get_width() * 3, image.get_height() * 3, Image.INTERPOLATE_NEAREST)
	var err := image.save_png("res://scenes/lvl_0/tests/result.png")
	if err != OK:
		push_error("Failed to save maze image: " + str(err))
		
	quit(0)
