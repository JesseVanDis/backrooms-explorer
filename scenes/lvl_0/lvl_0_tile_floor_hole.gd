## [AI-DOC] Floor hole tile that plays the main character's first-time voice lines when approaching, looking down into, and leaving the holes, plus the stranger's voice coming from inside the nearest hole
## spec: docs/ai/systems/map_generation.md
## status: partial

class_name TileFloorHole
extends Level0GridMap.TileObject

const _trigger_1_dist_intro: float = 5
var _trigger_1_intro: TriggerLite = null

const _trigger_2_dist_outro: float = 8
var _trigger_2_outro: TriggerLite = null

const _trigger_3_dist_inspect: float = 3
const _trigger_3_min_angle_deg_inspect: float = -40
const _trigger_3_lookat_max_angle_deviation: float = 30
var _trigger_3_inspect: TriggerLite = null

const _trigger_4_dist_stranger: float = 5
var _trigger_4_stranger: TriggerLite = null
# How far (metres) below the floor surface the stranger's voice comes from.
const _stranger_voice_depth: float = 3.0


var _lvl0: Lvl_0 = null

func _get_lvl0() -> Lvl_0:
	if not _lvl0:
		var level_root: LevelRoot = LevelRoot.get_root(source)
		if level_root is Lvl_0:
			_lvl0 = level_root as Lvl_0
	assert(_lvl0 != null)
	return _lvl0

# The inspect line describes what is inside the hole, so it only makes sense when the player really looks down into it.
# Direction is compared on the horizontal plane only, because the downward angle has its own limit.
func _is_player_looking_into_hole() -> bool:
	var camera: Camera3D = UtilsNode.find_camera_recursive(_get_lvl0().player)
	if camera == null:
		push_error("camera is null")
		return false

	var forward: Vector3 = -camera.global_basis.z.normalized()
	var pitch_degrees: float = rad_to_deg(asin(clampf(forward.y, -1.0, 1.0)))
	if pitch_degrees > _trigger_3_min_angle_deg_inspect:
		return false

	var forward_direction: Vector2 = UtilsMath.xz_normal(forward)
	var hole_direction: Vector2 = UtilsMath.xz_normal(tile_global_pos - camera.global_position)
	var deviation_degrees: float = rad_to_deg(absf(forward_direction.angle_to(hole_direction)))
	return deviation_degrees <= _trigger_3_lookat_max_angle_deviation

# Creates the triggers up front, because their stored player flags decide whether a line was already played by another hole tile.
func _init(a_source: Level0GridMap, a_tile_index: Vector3i, a_orientation: Level0GridMap.Rotation) -> void:
	super._init(a_source, a_tile_index, a_orientation)
	_trigger_1_intro = TriggerLite.new(a_source, "lvl_0_floor_hole_trigger_1", TriggerLite.Mode.PlayerVoice_PushFront)
	_trigger_1_intro.sounds = _get_lvl0().triggers_hole_1st_intro_sounds
	_trigger_2_outro = TriggerLite.new(a_source, "lvl_0_floor_hole_trigger_2", TriggerLite.Mode.PlayerVoice_PushBack)
	_trigger_2_outro.sounds = _get_lvl0().triggers_hole_1st_leave_sounds
	_trigger_3_inspect = TriggerLite.new(a_source, "lvl_0_floor_hole_trigger_3", TriggerLite.Mode.PlayerVoice_PushFront)
	_trigger_3_inspect.sounds = _get_lvl0().triggers_hole_1st_inspect_sounds
	_trigger_4_stranger = TriggerLite.new(a_source, "lvl_0_floor_hole_trigger_4", TriggerLite.Mode.PlayerVoice_PushBack)
	_trigger_4_stranger.sounds = _get_lvl0().triggers_hole_2nd_inspect_sounds

# The background sound is not freed here, because it follows the nearest hole and so must survive this tile being unloaded.
func destroy() -> void:
	super.destroy()

# Where the stranger's voice comes from in the hole at the given tile.
# The tile position is at the bottom of the floor cell, the surface the player walks on is at the top of it.
func _get_stranger_voice_position(hole_tile_index: Vector3i) -> Vector3:
	return source.to_global(source.map_to_local(hole_tile_index)) + Vector3.UP * (source.cell_size.y - _stranger_voice_depth)

# Stored on the level instead of on this tile, because the sound moves on to other holes while this tile can be unloaded.
# No player flag of its own, because it only fires together with trigger 4, which is already stored.
func _start_stranger_background() -> void:
	var lvl0: Lvl_0 = _get_lvl0()
	var background: TriggerLite = TriggerLite.new(source, "", TriggerLite.Mode.None, null, "lvl_0_floor_hole_trigger_4_background")
	background.sounds = [lvl0.triggers_hole_2nd_inspect_bg_sounds]
	background.sound_position = _get_stranger_voice_position(tile_index)
	background.sound_bus = SoundController.RAYTRACED_REVERB_BUS_NAME
	background.sound_max_distance = lvl0.triggers_hole_2nd_inspect_bg_range
	background.sound_attenuation_model = lvl0.triggers_hole_2nd_inspect_bg_attenuation_model
	background.sound_unit_size = lvl0.triggers_hole_2nd_inspect_bg_attenuation_unit_size
	background.sound_reverb_amount = lvl0.triggers_hole_2nd_inspect_bg_reverb_amount
	background.sound_reverb_room_size = lvl0.triggers_hole_2nd_inspect_bg_reverb_room_size
	lvl0.hole_stranger_background = background
	lvl0.hole_stranger_background_start_position = background.sound_position
	background.trigger()

# The stranger must not follow the player through the whole level. A hole that is too far away is ignored instead of
# clamping the position, so the voice always stays inside a real hole.
func _move_stranger_background(new_position: Vector3) -> void:
	var lvl0: Lvl_0 = _get_lvl0()
	if new_position.distance_to(lvl0.hole_stranger_background_start_position) <= lvl0.triggers_hole_2nd_inspect_bg_max_move_distance:
		lvl0.hole_stranger_background.sound_position = new_position

# Only while the sound plays the nearest hole still matters after trigger 4, so the tiles can stop tracking it afterwards.
func _is_stranger_background_playing() -> bool:
	var background: TriggerLite = _get_lvl0().hole_stranger_background
	return background != null && background.is_sound_playing # no push_error(...) intended, it only exists once trigger 4 fired

# The distance and the tile must always be stored together, otherwise the sound would move to a hole that is not the nearest.
func _store_as_nearest_hole(player: Player, distance_to_tile: float) -> void:
	player.store_float("lvl_0_floor_hole_nearest_distance", distance_to_tile)
	player.store_int("lvl_0_floor_hole_nearest_x", tile_index.x)
	player.store_int("lvl_0_floor_hole_nearest_z", tile_index.z)

# The outro needs the distance to the nearest of all holes, and the stranger's voice needs to know which hole that is,
# but a tile only knows its own distance. So every tile
# reports its distance each frame, and the result of the previous frame is returned because only that one is complete.
# Stored on the player, because that is what all hole tiles share.
# Returns UtilsMath.FLOAT_MAX when the previous frame has no result, e.g. on the first frame.
func _update_nearest_distance_to_a_hole(player: Player, distance_to_tile: float) -> float:
	var frame_index_current: int = Engine.get_process_frames()
	var frame_index: int = player.get_stored_int("lvl_0_floor_hole_frame", -1)
	var nearest_distance: float = player.get_stored_float("lvl_0_floor_hole_nearest_distance", UtilsMath.FLOAT_MAX)

	if frame_index_current == frame_index:
		if distance_to_tile < nearest_distance:
			_store_as_nearest_hole(player, distance_to_tile)
		return player.get_stored_float("lvl_0_floor_hole_nearest_distance_previous_frame", UtilsMath.FLOAT_MAX)

	# First hole tile of this frame: the stored distance is now the finished result of the previous frame.
	var nearest_distance_previous_frame: float = UtilsMath.FLOAT_MAX
	if frame_index_current == frame_index + 1:
		nearest_distance_previous_frame = nearest_distance
		if _is_stranger_background_playing():
			var nearest_tile_index: Vector3i = Vector3i(player.get_stored_int("lvl_0_floor_hole_nearest_x"), tile_index.y, player.get_stored_int("lvl_0_floor_hole_nearest_z"))
			_move_stranger_background(_get_stranger_voice_position(nearest_tile_index))
	player.store_int("lvl_0_floor_hole_frame", frame_index_current)
	_store_as_nearest_hole(player, distance_to_tile)
	player.store_float("lvl_0_floor_hole_nearest_distance_previous_frame", nearest_distance_previous_frame)
	return nearest_distance_previous_frame

# Checked every frame because the voice lines depend on the player's current distance and view direction.
# The stranger's voice starts together with trigger 4, whose stored player flag already makes it play only once for all holes.
func update(dt: float) -> void:
	super.update(dt)
	var player: Player = _get_lvl0().player
	
	# _player.activate_behaviour("lvl_0_landing")
	var horizontal_distance_to_tile: float = UtilsMath.xz_distance(player.global_position, tile_global_pos)
	
	if player.position.y < -10 && horizontal_distance_to_tile < 2.0 && !player.get_stored_bool("lvl_0_floor_hole_player_fall_triggered"):
		player.store_bool("lvl_0_floor_hole_player_fall_triggered", true)
		print("Hole fall anim activated")
		player.activate_behaviour("lvl_0_holefall")
	
	if !_trigger_1_intro.has_triggered && horizontal_distance_to_tile < _trigger_1_dist_intro:
		# print("TRIGGER INTRO!!!: " + str(distance_to_tile_sq))
		_trigger_1_intro.trigger()

	if _trigger_1_intro.has_triggered && !_trigger_3_inspect.has_triggered:
		# Horizontal distance, because the tile center is so far below the player that a 3D distance never gets within this range.
		if horizontal_distance_to_tile < _trigger_3_dist_inspect && _is_player_looking_into_hole():
			_trigger_3_inspect.trigger()
	
	# Tracked until the stranger's voice has ended, because that voice comes from the nearest hole.
	if _trigger_1_intro.has_triggered && (!_trigger_4_stranger.has_triggered || _is_stranger_background_playing()):
		var nearest_distance: float = _update_nearest_distance_to_a_hole(player, horizontal_distance_to_tile)
		if !_trigger_2_outro.has_triggered && nearest_distance != UtilsMath.FLOAT_MAX && nearest_distance > _trigger_2_dist_outro:
			_trigger_2_outro.trigger()
	
	if _trigger_2_outro.has_triggered && !_trigger_4_stranger.has_triggered && horizontal_distance_to_tile < _trigger_4_dist_stranger:
		_trigger_4_stranger.trigger()
		_start_stranger_background()
		
	
