## [AI-DOC] Area3D exposing trigger settings to the editor; the actual logic is delegated to a TriggerLite instance (trigger_lite.gd)
## spec: docs/ai/systems/interaction.md
## status: implemented

extends Area3D
class_name Trigger

## If empty, it will use the player as default.
@export var trigger_object: Node3D = null
@export var mode: TriggerLite.Mode = TriggerLite.Mode.None
@export var sounds: Array[AudioStream] = []
@export var trigger_delay_ms: int = 0

## If set, it will invoke player.set_flag("_[lvl_id]_trigger_[NAME]"), where [NAME] is whatever you put here. It also means if this flag is already set, the trigger will not happen.
@export var player_flag: String

@export_group("Condition")
@export var condition: TriggerLite.Condition = TriggerLite.Condition.OnEnter
@export var condition_arg_node: Node3D = null

var _trigger_lite: TriggerLite = null

# Why: the player is only available once the level root is ready, so TriggerLite creation is deferred.
func get_player() -> Player:
	var level_root: LevelRoot = get_node("/root/root") as LevelRoot
	if level_root == null:
		push_error("Level root not found in trigger '" + str(get_path()) + "'")
		return null
	return level_root.player

# Why: copies the editor-exposed settings into a new TriggerLite once the player exists, as TriggerLite needs it in its constructor.
func _try_init() -> void:
	if _trigger_lite != null:
		return # already initialized
	var player: Player = get_player()
	if player == null:
		return

	_trigger_lite = TriggerLite.new(get_tree(), player, self)
	_trigger_lite.trigger_object = trigger_object
	_trigger_lite.mode = mode
	_trigger_lite.sounds = sounds
	_trigger_lite.trigger_delay_ms = trigger_delay_ms
	_trigger_lite.player_flag = player_flag
	_trigger_lite.condition = condition
	_trigger_lite.condition_arg_node = condition_arg_node

func _ready() -> void:
	_try_init()

func _exit_tree() -> void:
	_trigger_lite.destroy()
	_trigger_lite = null

# Why: forwards the physics tick so TriggerLite can evaluate its condition.
func _physics_process(dt: float) -> void:
	_try_init()
	if _trigger_lite == null:
		return
	await _trigger_lite.physics_process(dt)
