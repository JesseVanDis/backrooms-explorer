## [AI-DOC] One-shot trigger logic without a node of its own: condition checks, player flag, and voice or positional sound playback
## spec: docs/ai/systems/interaction.md
## status: implemented

class_name TriggerLite


enum Mode {
	None,
	PlayerVoice_Replace,
	PlayerVoice_PushBack,
	PlayerVoice_PushFront,
}

enum Condition {
	OnEnter,
	OnLeave,
	WhileInside_PlayerLookAtNode,
	WhileInside_PlayerLookAtNode_DirectLineOfSight,
}


## If empty, it will use the player as default.
var trigger_object: Node3D = null
var sounds: Array[AudioStream] = []
# var trigger_delay_ms: int = 0
## Global position the sound comes from, only used by Mode.None. If not set (Vector3.INF), it comes from the area, or from the player if there is no area.
## Can be changed while the sound is playing, to move it.
var sound_position: Vector3 = Vector3.INF:
	set(value):
		sound_position = value
		if value.is_finite() && is_instance_valid(_audio_player): # no push_error(...) intended, it only exists once a sound was played
			_audio_player.global_position = value
## Audio bus of the sound, only used by Mode.None. The player voice has its own bus.
var sound_bus: StringName = &"Master"
## Distance (metres) past which the sound can not be heard at all, only used by Mode.None. 0 = no limit.
var sound_max_distance: float = 0.0
## How the sound gets quieter over distance, only used by Mode.None.
var sound_attenuation_model: AudioStreamPlayer3D.AttenuationModel = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
## Higher = the sound stays loud over a larger distance, only used by Mode.None.
var sound_unit_size: float = 10.0
## Loudness (0.0 - 1.0) of the extra reverb, on top of any effects of sound_bus, only used by Mode.None. 0 = no extra reverb.
var sound_reverb_amount: float = 0.0
## Size (0.0 - 1.0) of the space the extra reverb imitates, only used by Mode.None.
var sound_reverb_room_size: float = 0.8

## If set, it will invoke player.store_bool("_[lvl_id]_trigger_[NAME]", true), where [NAME] is whatever you put here. It also means if this flag is already set, the trigger will not happen.
var _player_flag: String

var condition: Condition = Condition.OnEnter
var condition_arg_node: Node3D = null

var _has_triggered: bool = false
var _audio_player: AudioStreamPlayer3D = null
var _reverb_bus_name: StringName = &""
var _area: Area3D
var _mode: Mode = Mode.None
var _name: String = ""
#var _scene_tree: SceneTree = null
var _level_root: LevelRoot = null
var _sender_object: Node = null
var _is_target_inside: bool = false
var _was_target_ever_inside: bool = false
var _is_validated: bool = false

## Only for Mode.None; the player voice has its own queue. Lets the owner stop updating sound_position once the sound ended.
var is_sound_playing: bool:
	get:
		return is_instance_valid(_audio_player) && _audio_player.playing

var has_triggered: bool:
	get: 
		if _has_triggered:
			return true
		if !_player_flag.is_empty():
			if _level_root.player.get_stored_bool(player_flag_formatted):
				_has_triggered = true
		return _has_triggered

# Why: validation and signal connection must happen exactly once, otherwise the area signals get connected again every physics tick.
func _init(sender_object: Node, player_flag: String = "", mode: Mode = Mode.None, area: Area3D = null, a_name: String = "") -> void:
	_level_root = LevelRoot.get_root(sender_object)
	_sender_object = sender_object
	#_scene_tree = scene_tree
	_mode = mode
	_area = area
	_player_flag = player_flag
	_name = a_name
	assert(_level_root != null)
	if _name == "" && _area:
		_name = String(_area.get_path()).split("/")[1]

	if _area:
		_area.body_entered.connect(_on_body_entered)
		_area.body_exited.connect(_on_body_exited)

# Why: the settings are assigned after construction, so they can only be validated once, on the first tick.
func _validate() -> void:
	_is_validated = true
	if condition == Condition.WhileInside_PlayerLookAtNode && condition_arg_node == null:
		push_error("condition Condition.PlayerLookAtNode requires a valid condition_arg_node in trigger '" + _name + "'")
	if condition == Condition.WhileInside_PlayerLookAtNode_DirectLineOfSight && condition_arg_node == null:
		push_error("condition Condition.WhileInside_PlayerLookAtNode_DirectLineOfSight requires a valid condition_arg_node in trigger '" + _name + "'")

# the audio player can be a child of a node that outlives this trigger (e.g. the grid map), so it has to be freed here.
func destroy() -> void:
	if is_instance_valid(_audio_player): # no push_error(...) intended, it only exists once a sound was played
		_audio_player.queue_free()
	_audio_player = null

# a sound with its own position must not move along with the player, so it is attached to the sender instead.
# Not to the level root, because that one can be outside the viewport (and thus the 3D world) the player is in.
func _get_audio_player_parent() -> Node:
	if sound_position.is_finite():
		return _sender_object
	if _area:
		return _area
	return _level_root.player

func _on_body_exited(body: Node3D) -> void:
	var target_trigger: Node3D = trigger_object
	if target_trigger == null:
		target_trigger = _level_root.player
	if body == target_trigger:
		_is_target_inside = false

func _on_body_entered(body: Node3D) -> void:
	var target_trigger: Node3D = trigger_object
	if target_trigger == null:
		target_trigger = _level_root.player
	if body == target_trigger:
		_is_target_inside = true
		_was_target_ever_inside = true

var player_flag_formatted: String:
	get():
		if _player_flag:
			return "_" + _name + "_trigger_" + _player_flag
		return ""

func check_trigger_physics_process(_delta: float) -> bool:
	if !_is_validated:
		_validate()
	if _level_root.player == null:
		return false
	
	if !_level_root.player.started:
		return false
	
	if has_triggered:
		return false
	
	var should_trigger: bool = false
	
	match condition:
		Condition.OnEnter:
			if _is_target_inside:
				should_trigger = true
		
		Condition.OnLeave:
			if _was_target_ever_inside && !_is_target_inside:
				should_trigger = true
		
		Condition.WhileInside_PlayerLookAtNode:
			if _is_target_inside:
				var camera: Camera3D = UtilsNode.find_camera_recursive(_level_root.player)
				var to_node: Vector3 = (condition_arg_node.global_position - camera.global_position).normalized()
				var forward: Vector3 = -camera.global_basis.z
				var dot: float = forward.dot(to_node)
				if dot > 0.85: # Approximately 30 degrees
					should_trigger = true
		
		Condition.WhileInside_PlayerLookAtNode_DirectLineOfSight:
			if _is_target_inside:
				var camera: Camera3D = UtilsNode.find_camera_recursive(_level_root.player)
				var to_node: Vector3 = (condition_arg_node.global_position - camera.global_position).normalized()
				var forward: Vector3 = -camera.global_basis.z
				var dot: float = forward.dot(to_node)
				if dot > 0.85: # Approximately 30 degrees
					# check if there is somethign blocking the view
					var target_area: Area3D = condition_arg_node as Area3D
					if target_area == null:
						target_area = condition_arg_node.get_parent() as Area3D
					if target_area == null:
						push_error("WhileInside_PlayerLookAtNode_DirectLineOfSight does not work on a target who is not part of an Area3D")
					else:
						var from_pos: Vector3 = camera.global_position
						var to_pos: Vector3 = condition_arg_node.global_position
						# var query := PhysicsRayQueryParameters3D.create(camera.global_position, condition_arg_node.global_position)
						
						var space_state: PhysicsDirectSpaceState3D = _level_root.player.get_world_3d().direct_space_state
						# use global coordinates, not local to node
						var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from_pos, to_pos)
						query.collide_with_areas = true
						var result: Dictionary = space_state.intersect_ray(query)
						
						# query.exclude = [get_player()]
						#var result := camera.get_world_3d().direct_space_state.intersect_ray(query)
						#print("cam pos: " + str(from_pos) + ", to pos: " + str(to_pos) + " raytrace empty: " + str(result.is_empty()))
						var has_line_of_sight: bool = (
							not result.is_empty()
							and result["collider"] == target_area
						)
						if has_line_of_sight:
							should_trigger = true	
	
	return should_trigger

func trigger() -> void:
	_has_triggered = true
	if _area:
		print("Triggered '" + str(_area.get_path()) + "'")
	if !_player_flag.is_empty():
		_level_root.player.store_bool(player_flag_formatted, true)
	_trigger()
	

# Godot can only apply effects to a whole bus, so a sound with its own reverb needs its own bus. It sends to sound_bus,
# so the effects of that bus are kept.
func _get_or_create_reverb_bus() -> StringName:
	if _reverb_bus_name.is_empty():
		_reverb_bus_name = StringName("TriggerLiteReverb_" + str(get_instance_id()))
		var new_bus_index: int = AudioServer.bus_count
		AudioServer.add_bus()
		AudioServer.set_bus_name(new_bus_index, _reverb_bus_name)
		AudioServer.set_bus_send(new_bus_index, sound_bus)
		AudioServer.add_bus_effect(new_bus_index, AudioEffectReverb.new())
		_audio_player.tree_exited.connect(_remove_bus.bind(_reverb_bus_name))

	var bus_index: int = AudioServer.get_bus_index(_reverb_bus_name)
	if bus_index == -1:
		push_error("audio bus '" + _reverb_bus_name + "' not found in trigger '" + _name + "'")
		return sound_bus
	var reverb: AudioEffectReverb = AudioServer.get_bus_effect(bus_index, 0) as AudioEffectReverb
	if reverb == null:
		push_error("reverb effect is null in trigger '" + _name + "'")
		return sound_bus
	reverb.wet = sound_reverb_amount
	reverb.room_size = sound_reverb_room_size
	return _reverb_bus_name

# Buses are global, so they would pile up if they were not removed together with their audio player. Static, because
# the player also leaves the tree on a level change, or after this trigger itself is already gone.
static func _remove_bus(bus_name: StringName) -> void:
	var bus_index: int = AudioServer.get_bus_index(bus_name)
	if bus_index == -1:
		push_error("audio bus '" + bus_name + "' not found")
		return
	AudioServer.remove_bus(bus_index)

# executes the action of the mode; the audio player is only created here, so triggers that never fire do not cost a node.
func _trigger() -> void:
	match _mode:
		Mode.None:
			if sounds.size() == 0:
				pass
			elif sounds.size() == 1:
				if sounds.front() == null:
					push_error("AudioStream is null in trigger '" + _name + "'")
					return
				if _audio_player == null:
					_audio_player = AudioStreamPlayer3D.new()
					_get_audio_player_parent().add_child(_audio_player)
				if sound_position.is_finite():
					_audio_player.global_position = sound_position
				_audio_player.bus = _get_or_create_reverb_bus() if sound_reverb_amount > 0.0 else sound_bus
				_audio_player.max_distance = sound_max_distance
				_audio_player.attenuation_model = sound_attenuation_model
				_audio_player.unit_size = sound_unit_size
				_audio_player.stream = sounds.front()
				_audio_player.play()
			else:
				push_error("Non-voice sound sequence not implemented yet.")
		
		Mode.PlayerVoice_Replace:
			_level_root.player.replace_voice(sounds)
		
		Mode.PlayerVoice_PushBack:
			_level_root.player.push_back_voice(sounds)
				
		Mode.PlayerVoice_PushFront:
			_level_root.player.push_front_voice(sounds)
		
