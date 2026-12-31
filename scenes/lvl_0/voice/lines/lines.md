## General
 - Run ```tools/text-to-speech.sh``` to generate voice files from the given actors and lines
 - Actors can be defined globally in ```tools/text-to-speech/base.md``` as well.
---
 - **NOTE:** This file will not delete voice files. only replace them. 
   - Some of them have been manually adjusted with audio software, and should not be re-generated.
   - When ```seed``` is set to ```-1```, it will not ever (re)generate it. Useful for voices which were later changed externally with audio software. 
---


## Actors
| Actor          | ReferenceAudio                                           | Reference_Text | Speed |
|----------------|----------------------------------------------------------|----------------|-------|
| Teen from hole | scenes/lvl_0/voice/voice_holes_convo1_stanger_join3.flac | Join! Jump!    |       |
| hole woman     | scenes/lvl_0/voice/reference_hole_woman.wav              |                | 1.0   |
| hole man       | scenes/lvl_0/voice/reference_hole_man.wav                |                | 1.2   |







## Lines
### holes_convo1

| Actor      | Filename     | Text                                                | Seed |
|------------|--------------|-----------------------------------------------------|------|
| MC         |              | More of those holes...                              |      |
| MC         |              | [surprised] its... pulling me slightly towards it   |      |
| hole woman | hole_line_1  | Did you put the washing machine on?                 |      |
| hole man   | hole_line_2  | Yeah, about half an hour ago.                       |      |      
| hole woman | hole_line_3  | Oh, okay. I thought I heard it earlier.             |      |
| hole man   | hole_line_4  | That was probably the dishwasher.                   |      |
| hole woman | hole_line_5  | Right. Do we have any clean tea towels?             |      |
| hole man   | hole_line_6  | There's one hanging on the oven.                    |      |

