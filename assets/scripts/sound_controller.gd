## [AI-DOC] Applies exported reverb settings to the 'RaytracedReverb' audio bus effect and restores the defaults when leaving the tree. Makes every 3D sound louder when the player faces it and softer when facing away
## spec: docs/ai/systems/audio.md
## status: partial

extends Node

class_name SoundController

const RAYTRACED_REVERB_BUS_NAME: StringName = &"RaytracedReverb"

const DEFAULT_ROOM_SIZE: float = 1.0
const DEFAULT_DAMPING: float = 0.5
const DEFAULT_SPREAD: float = 1.0
const DEFAULT_HIGH_PASS: float = 1.0
const DEFAULT_DRY: float = 1.0
const DEFAULT_WET: float = 0.5
const DEFAULT_PREDELAY_MSEC: float = 150.0
const DEFAULT_PREDELAY_FEEDBACK: float = 0.4

# Sounds closer than this (metres) to the ears have no meaningful direction, so facing does not change them.
const FACING_MIN_DISTANCE: float = 0.5
# From this distance (metres) on, facing has its full effect. In between it fades in, so walking through a sound does not click.
const FACING_FULL_DISTANCE: float = 1.0
# Must run after all scripts that set a volume, and before the audio players apply it (they get this priority + 1).
const FACING_PHYSICS_PRIORITY: int = 1000

# The volumes of one sound without the facing offset, so the offset never adds up and other scripts can still set volume_db.
class FacingState:
	var base_volume_db: float = 0.0
	var base_max_db: float = 0.0
	var applied_volume_db: float = NAN
	var applied_max_db: float = NAN

var _facing_states: Dictionary[AudioStreamPlayer3D, FacingState] = {}

@export_group("Facing Options")
## Volume change of a 3D sound when looking straight at it.
@export_range(-24.0, 12.0, 0.1, "suffix:dB") var facing_towards_db: float = 3.0
## Volume change of a 3D sound when looking straight away from it. In between, the volume changes gradually.
@export_range(-60.0, 0.0, 0.1, "suffix:dB") var facing_away_db: float = -9.0

@export_group("Reverb Options")
@export var reverb_enabled: bool = false:
	set(value):
		reverb_enabled = value
		_update_sound_settings()
	
@export_range(0.0, 1.0) var room_size: float = DEFAULT_ROOM_SIZE:
	set(value):
		room_size = value
		_update_sound_settings()

@export_range(0.0, 1.0) var damping: float = DEFAULT_DAMPING:
	set(value):
		damping = value
		_update_sound_settings()

@export_range(0.0, 1.0) var spread: float = DEFAULT_SPREAD:
	set(value):
		spread = value
		_update_sound_settings()

@export_range(0.0, 1.0) var high_pass: float = DEFAULT_HIGH_PASS:
	set(value):
		high_pass = value
		_update_sound_settings()

@export_range(0.0, 1.0) var dry: float = DEFAULT_DRY:
	set(value):
		dry = value
		_update_sound_settings()

@export_range(0.0, 1.0) var wet: float = DEFAULT_WET:
	set(value):
		wet = value
		_update_sound_settings()

@export_range(0.0, 500.0) var predelay_msec: float = DEFAULT_PREDELAY_MSEC:
	set(value):
		predelay_msec = value
		_update_sound_settings()

@export_range(0.0, 1.0) var predelay_feedback: float = DEFAULT_PREDELAY_FEEDBACK:
	set(value):
		predelay_feedback = value
		_update_sound_settings()

var _is_ready: bool = false

# Sounds can be created at any moment (e.g. by a trigger), so besides the existing ones, all new ones are registered as well.
func _ready() -> void:
	_is_ready = true
	print("Sound controller STARTED")
	_update_sound_settings()

	process_physics_priority = FACING_PHYSICS_PRIORITY
	get_tree().node_added.connect(_register_facing_sound)
	get_tree().node_removed.connect(_unregister_facing_sound)
	for node: Node in get_viewport().find_children("*", "AudioStreamPlayer3D", true, false):
		_register_facing_sound(node)

# The audio players read their volume in the physics step, so updating it in _process could be too late.
func _physics_process(_dt: float) -> void:
	_update_facing_volumes()

# The sounds can outlive this controller, so they get their own volume back.
func _exit_tree() -> void:
	get_tree().node_added.disconnect(_register_facing_sound)
	get_tree().node_removed.disconnect(_unregister_facing_sound)
	for sound: AudioStreamPlayer3D in _facing_states.keys():
		_unregister_facing_sound(sound)
	_reset_to_defaults()
	print("Sound controller KILLED")

# Sounds of the player itself (voice, footsteps) are skipped, because the player can not face away from those.
# Sounds in another viewport are skipped too, because those have a different listener.
func _register_facing_sound(node: Node) -> void:
	var sound: AudioStreamPlayer3D = node as AudioStreamPlayer3D
	if sound == null: # no push_error(...) intended, this is called for every node that is added
		return
	if _facing_states.has(sound) || sound.get_viewport() != get_viewport():
		return
	var parent: Node = sound.get_parent()
	while parent != null: # no push_error(...) intended, null is the end of the tree
		if parent is Player:
			return
		parent = parent.get_parent()
	sound.process_physics_priority = FACING_PHYSICS_PRIORITY + 1
	_facing_states[sound] = FacingState.new()

# A sound that is moved to another parent is removed and added again, so without restoring it the offset would add up.
func _unregister_facing_sound(node: Node) -> void:
	var sound: AudioStreamPlayer3D = node as AudioStreamPlayer3D
	if sound == null || !_facing_states.has(sound): # no push_error(...) intended, this is called for every node that is removed
		return
	var state: FacingState = _facing_states[sound]
	if sound.volume_db == state.applied_volume_db:
		sound.volume_db = state.base_volume_db
	if sound.max_db == state.applied_max_db:
		sound.max_db = state.base_max_db
	_facing_states.erase(sound)

# The volume change for a sound at the given position. The full 3D view direction is used, so that looking up or down
# at a sound matters as well: the panning of Godot itself hardly changes for sounds above or below the player.
func _get_facing_offset_db(listener: Node3D, sound_position: Vector3) -> float:
	var to_sound: Vector3 = sound_position - listener.global_position
	var distance: float = to_sound.length()
	if distance <= FACING_MIN_DISTANCE:
		return 0.0
	var forward: Vector3 = -listener.global_basis.z.normalized()
	var facing: float = (forward.dot(to_sound / distance) + 1.0) * 0.5 # 0.0 = facing away, 1.0 = looking at it
	var strength: float = clampf(inverse_lerp(FACING_MIN_DISTANCE, FACING_FULL_DISTANCE, distance), 0.0, 1.0)
	return lerpf(facing_away_db, facing_towards_db, facing) * strength

# Godot has no setting for the direction the listener faces, so the volume of each playing sound is adjusted instead.
# max_db is moved along, because it caps the volume of nearby sounds, which would hide the effect.
func _update_facing_volumes() -> void:
	var listener: Node3D = get_viewport().get_audio_listener_3d()
	if listener == null: # no push_error(...) intended, without a listener Godot uses the camera as well
		listener = get_viewport().get_camera_3d()
	if listener == null: # no push_error(...) intended, there is no camera yet while a level loads
		return

	for sound: AudioStreamPlayer3D in _facing_states:
		if !sound.playing:
			continue
		var state: FacingState = _facing_states[sound]
		# A different value than the one applied last means another script changed it, so that is the new base.
		if sound.volume_db != state.applied_volume_db:
			state.base_volume_db = sound.volume_db
		if sound.max_db != state.applied_max_db:
			state.base_max_db = sound.max_db
		var offset_db: float = _get_facing_offset_db(listener, sound.global_position)
		sound.volume_db = state.base_volume_db + offset_db
		sound.max_db = state.base_max_db + offset_db
		# Read back, because the engine stores these with less precision.
		state.applied_volume_db = sound.volume_db
		state.applied_max_db = sound.max_db

func _update_sound_settings() -> void:
	if not _is_ready:
		return
		
	if not is_inside_tree():
		return
		
	var bus_index := AudioServer.get_bus_index(RAYTRACED_REVERB_BUS_NAME)
	if bus_index == -1:
		push_error("AudioBus 'RaytracedReverb' not found.")
		return
	
	AudioServer.set_bus_effect_enabled(bus_index, 0, reverb_enabled)
	
	var effect := AudioServer.get_bus_effect(bus_index, 0)
	if effect == null:
		push_error("AudioEffect at index 0 on bus 'RaytracedReverb' is null.")
		return
	
	var reverb_effect := effect as AudioEffectReverb
	if reverb_effect == null:
		push_error("AudioEffect at index 0 on bus 'RaytracedReverb' is not an AudioEffectReverb.")
		return
		
	reverb_effect.room_size = room_size
	reverb_effect.damping = damping
	reverb_effect.spread = spread
	reverb_effect.hipass = high_pass
	reverb_effect.dry = dry
	reverb_effect.wet = wet
	reverb_effect.predelay_msec = predelay_msec
	reverb_effect.predelay_feedback = predelay_feedback

func _reset_to_defaults() -> void:
	var bus_index := AudioServer.get_bus_index(RAYTRACED_REVERB_BUS_NAME)
	if bus_index == -1:
		push_error("AudioBus 'RaytracedReverb' not found.")
		return
		
	AudioServer.set_bus_effect_enabled(bus_index, 0, false)
	
	var effect := AudioServer.get_bus_effect(bus_index, 0)
	if effect == null:
		push_error("AudioEffect at index 0 on bus 'RaytracedReverb' is null.")
		return
	
	var reverb_effect := effect as AudioEffectReverb
	if reverb_effect == null:
		push_error("AudioEffect at index 0 on bus 'RaytracedReverb' is not an AudioEffectReverb.")
		return
	
	# Godot default values for AudioEffectReverb
	reverb_effect.room_size = DEFAULT_ROOM_SIZE
	reverb_effect.damping = DEFAULT_DAMPING
	reverb_effect.spread = DEFAULT_SPREAD
	reverb_effect.hipass = DEFAULT_HIGH_PASS
	reverb_effect.dry = DEFAULT_DRY
	reverb_effect.wet = DEFAULT_WET
	reverb_effect.predelay_msec = DEFAULT_PREDELAY_MSEC
	reverb_effect.predelay_feedback = DEFAULT_PREDELAY_FEEDBACK
