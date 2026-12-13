## [AI-DOC] Displays live performance statistics in the shared in-game UI.
## spec: docs/ai/systems/ui_subtitles.md
## status: implemented

extends Control
class_name IngameStats

const FRAMES_PER_SECOND_FORMAT: String = "FPS: %d"

@onready var _frames_per_second_label: Label = $_frames_per_second

# Keeps the current frame rate visible during exploration without coupling it to subtitle playback.
func _process(_delta: float) -> void:
	_frames_per_second_label.text = FRAMES_PER_SECOND_FORMAT % Engine.get_frames_per_second()