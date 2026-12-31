## General
Sections 'Settings', 'Actors', and 'Lines' is actually read by text-to-speech.sh. Please do not change the headers for the table format. only add, remove or change existing rows
 - to generate a good reference voice, try this transcription:
   - ```What next? What did you rave about? What people do rave about.... Well, brother, now I must not lose time. To work. Why, it’s all about a house-painter.... We are getting him out of a mess! Though indeed there’s nothing to fear now. The matter is absolutely self-evident. We only put on steam.```

## Settings
| Setting             | Value   |
|---------------------|---------|
| language            | English |
| default_temperature | 0.9     |
| default_top_p       | 1.0     |
| default_seed        | 1       |
| file_prefix         | voice_  |
| line_pause          | -0.2    |


## Emotions
| Emotion           | description                                                                                                                                                                                                                                            |
|-------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Normal            | Speak in a natural, conversational voice. Use a balanced vocal volume, comfortable speaking pace and clear pronunciation. Keep the delivery relaxed, neutral and authentic, without exaggerated emotion or dramatic emphasis.                          |
| Whisper, whispers | Speak in a very soft, intimate whisper. Use a low vocal volume, gentle breathy delivery and minimal vocal projection. Articulate the words clearly while maintaining a quiet, confidential tone, as if speaking directly into someone's ear.           |
| Sad               | Speak in a deeply sad and sorrowful voice. Use a softer, slower delivery with subdued energy and a slightly trembling vocal quality. Allow subtle pauses and emotional hesitation, as if struggling to hold back tears.                                |
| Yell, Yells       | Shout very loudly, at the top of your lungs, as if calling someone far away..                                                                                                                                                                          |
| Happy             | Speak with genuine happiness and enthusiasm. Use a bright, warm and expressive voice with an upbeat rhythm, lively intonation and a naturally smiling vocal quality. Sound cheerful, positive and genuinely delighted.                                 |
| Surprised         | Speak with genuine surprise and astonishment. Use expressive pitch variation, a slightly heightened vocal tone and spontaneous-sounding reactions. Begin with a moment of hesitation, then deliver the words with a sense of disbelief and excitement. |


## Actors
| Actor | ReferenceAudio                          | Reference_Text | Speed |
|-------|-----------------------------------------|----------------|-------|
| MC    | tools/text-to-speech/reference_mc.wav   |                | 1.0   |

