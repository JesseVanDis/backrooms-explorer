## spec: docs/ai/systems/interaction.md
## status: implemented

extends Area3D
class_name Trigger

## If empty, it will use the player as default.
@export var trigger_object: Node3D = null
@export var mode: TriggerLite.Mode = TriggerLite.Mode.None
@export var sounds: Array[AudioStream] = []
@export var trigger_delay_ms: int = 0

## If set, it will invoke player.store_bool("_[lvl_id]_trigger_[NAME]", true), where [NAME] is whatever you put here. It also means if this flag is already set, the trigger will not happen.
@export var player_flag: String

@export_group("Condition")
@export var condition: TriggerLite.Condition = TriggerLite.Condition.OnEnter
@export var condition_arg_node: Node3D = null

var _trigger_lite: TriggerLite = null
var _is_trigger_pending: bool = false
var _remaining_delay_seconds: float = 0.0

# Why: the player is only available once the level root is ready, so TriggerLite creation is deferred.
func get_player() -> Player:
	var level_root: LevelRoot = LevelRoot.get_root(self)
	if level_root == null:
		return null
	return level_root.player

# Why: copies the editor-exposed settings into a new TriggerLite once the player exists, as TriggerLite needs it in its constructor.
func _try_init() -> void:
	if _trigger_lite != null:
		return # already initialized

	_trigger_lite = TriggerLite.new(self, player_flag, mode, self)
	_trigger_lite.trigger_object = trigger_object
	_trigger_lite.sounds = sounds
	_trigger_lite.condition = condition
	_trigger_lite.condition_arg_node = condition_arg_node

func _ready() -> void:
	_try_init()

func _exit_tree() -> void:
	_trigger_lite.destroy()
	_trigger_lite = null

# Why: the delay must fast-forward together with the player's fast mode, which a SceneTreeTimer cannot do.
func _update_pending_trigger(dt: float) -> void:
	var player: Player = get_player()
	if player == null:
		push_error("player is null while a delayed trigger is pending")
		return
	_remaining_delay_seconds -= dt * player.game_speed_multiplier
	if _remaining_delay_seconds <= 0.0:
		_is_trigger_pending = false
		_trigger_lite.trigger()

# Why: forwards the physics tick so TriggerLite can evaluate its condition, or counts down the delay once the condition was met.
func _physics_process(dt: float) -> void:
	_try_init()
	if _trigger_lite == null:
		return
	if _is_trigger_pending:
		_update_pending_trigger(dt)
		return # a delayed trigger is already waiting; do not queue another one every tick
	if _trigger_lite.check_trigger_physics_process(dt):
		if trigger_delay_ms > 0:
			_remaining_delay_seconds = trigger_delay_ms / 1000.0
			_is_trigger_pending = true
			return
		_trigger_lite.trigger()
