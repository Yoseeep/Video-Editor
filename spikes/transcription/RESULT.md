# Transcripción de macOS: resultado

Probado el 25-12-2026 en un Mac virtual de GitHub con macOS 26.7.3.

- `SpeechTranscriber`, el motor de Apple para conversación normal, **no está disponible en los Mac virtuales** (`isAvailable` es falso). Su calidad solo se puede comprobar en un Mac de verdad.
- `DictationTranscriber`, el de dictado, sí funciona. Modelo de español instalado en 18 s; 8 minutos de voz en 50 s.
- Da inicio y fin de cada palabra, y las pausas largas quedan fuera de las palabras.
- Con una voz sintética se equivoca mucho («de envidia» por «de un vídeo»). No sirve para juzgar la calidad del otro motor ni con voz real.
- No pidió ningún permiso en la línea de comandos.
- Según una [lista obtenida en un Mac real](https://noteymeet.com/guides/transcription-languages-mac), no publicada por Apple, `SpeechTranscriber` admite español de España, México, Chile y Estados Unidos.
- El modelo lo guarda macOS y lo comparte con otras apps. Al [liberar la reserva](https://developer.apple.com/documentation/speech/assetinventory), macOS lo borra más adelante, cuando decide.
