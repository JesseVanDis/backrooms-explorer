## [AI-DOC] Level 0 root that resolves its authored map before streaming chunks, precomputes shared visibility offsets asynchronously, and places/removes graphics and collision shapes around the player
## spec: scenes/lvl_0/docs/SPEC.md
## status: partial
## notes: also activates the landing AnimationTree behaviour when the falling player first hits the floor; resolves the Map child before preload-time chunk attachment

class_name Lvl_0
extends LevelRoot

var _did_hit_floor: bool = false


# Resolves the map before direct-start chunk loading so an invalid scene tree cannot leave startup retrying forever.
func _ready() -> void:
	super._ready()
	
	_player.add_behaviour("lvl_0_landing", "parameters/lvl_0_landing/request", {
							"player_max_look_freedom_degrees_v": 10.0,
							"player_max_look_freedom_degrees_h": 0.0,
							"player_movement_multiplier": 0.0,
							"actions_at_millisecond": [
								{600:  {"set_animation_speed": 0.13}},
								{1000: {"set_animation_speed": 0.3}},
								{2000: {"set_animation_speed": 1.0}}
							]
						})
		

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:
	_handle_player_landing()

func _handle_player_landing() -> void:
	if _player:
		if !_did_hit_floor && _player.is_on_floor():
			_player.activate_behaviour("lvl_0_landing")
			_did_hit_floor = true
