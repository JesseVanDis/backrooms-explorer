## [AI-DOC] Displays the live frame rate and the in-game time (hh:mm:ss) in the shared in-game UI.
## spec: docs/ai/systems/ui_subtitles.md
## status: implemented

extends Control
class_name IngameStats

const FRAMES_PER_SECOND_FORMAT: String = "FPS: %d"
const GAME_TIME_FORMAT: String = "%02d:%02d:%02d"

# Static, because every level instances its own UI while the time has to keep counting across level transitions.
static var _game_time_seconds: float = 0.0

@onready var _frames_per_second_label: Label = $_frames_per_second
@onready var _game_time_label: Label = $_game_time

# Keeps the current frame rate and in-game time visible during exploration without coupling it to subtitle playback.
func _process(_delta: float) -> void:
	_frames_per_second_label.text = FRAMES_PER_SECOND_FORMAT % Engine.get_frames_per_second()
	_game_time_label.text = _format_game_time(_game_time_seconds)

# Lets the player drive the clock, because only the player knows how much game time passes in fast mode.
func advance_game_time(game_delta: float) -> void:
	_game_time_seconds += game_delta

# Converts the raw seconds to hh:mm:ss, so long play sessions stay readable.
func _format_game_time(time_seconds: float) -> String:
	const SECONDS_PER_MINUTE: int = 60
	const SECONDS_PER_HOUR: int = 3600
	var total_seconds: int = floori(time_seconds)
	var hours: int = floori(total_seconds / float(SECONDS_PER_HOUR))
	var minutes: int = floori((total_seconds % SECONDS_PER_HOUR) / float(SECONDS_PER_MINUTE))
	var seconds: int = total_seconds % SECONDS_PER_MINUTE
	return GAME_TIME_FORMAT % [hours, minutes, seconds]
