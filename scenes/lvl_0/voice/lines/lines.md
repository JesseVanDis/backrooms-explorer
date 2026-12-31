## General
 - Run ```tools/text-to-speech.sh``` to generate voice files from the given actors and lines
 - Actors can be defined globally in ```tools/text-to-speech/base.md``` as well.
---
 - **NOTE:** This file will not delete voice files. only replace them. 
   - Some of them have been manually adjusted with audio software, and should not be re-generated.
   - When ```seed``` is set to ```-1```, it will not ever (re)generate it. Useful for voices which were later changed externally with audio software. 
---


## Actors
| Actor          | ReferenceAudio           | Reference_Text                                            |
|----------------|--------------------------|-----------------------------------------------------------|
| Teen from hole | scenes/lvl_0/voice/voice_holes_convo1_stanger_join3.flac | Join! Jump!  |




## Lines
### holes_convo1

| Actor          | Filename      | Text                                       | Seed |
|----------------|---------------|--------------------------------------------|------|
| MC             | Hello_yell    | [yells] Hello? How are you!!!.... hello!!! |      |
| MC             | Hello_whisper | [whispers]Is anybody there?                |      |
| Teen from hole | Join1         | Come on, join me down here!                |      |      


