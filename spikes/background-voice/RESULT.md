# Voz que queda en el fondo: resultado

Prueba del 26 de diciembre de 2026 en un Mac de GitHub, con una voz real y tres sintéticas, eco de habitación añadido y, en tres de las cuatro, teclas de verdad ([ESC-50](https://github.com/karolpiczak/ESC-50)).

El fondo era el original menos la voz aislada. Con eco, en él quedaba voz solo 9 a 16 dB por debajo de la original. Pasar el aislador otra vez por el fondo quitaba 1 o 2 dB.

Una primera versión de `BackgroundCleaner` bajaba esa voz de 10 a 13 dB más. Seguía oyéndose, y en la pista de fondo no debe oírse nada de ella.

Ahora, mientras alguien habla o dura su eco, no sale nada del fondo recibido. En su lugar suena un ruido con el tono y el nivel de la habitación cuando nadie habla. De los golpes secos se dejan pasar los agudos, desde 4 kHz, y se imitan los graves.

| | Parecido con la voz, antes | Ahora | Golpes más fuertes |
|---|---|---|---|
| Voz real, teclas | -30 dB | -75 dB | 3,8 dB menos |
| Mónica, teclas | -31 dB | -67 dB | 7,5 dB menos |
| Otra voz, mucho eco, teclas | -17 dB | -65 dB | 3,5 dB menos |
| Mónica, golpes y zumbido | -19 dB | -85 dB | 8,5 dB menos |

El parecido es la parte de la señal que sigue la forma de la voz original. Un reconocedor (faster-whisper `small`, forzado a escribir siempre algo) sacaba palabras de la frase del fondo sin limpiar en dos de las cuatro escenas. Del limpio no saca ninguna en ninguna.

Lo que se pierde: los sonidos suaves y la música que coinciden con la voz se cambian por ruido de habitación. La pista de voz no cambia. La limpieza va a unas 80 veces la velocidad real.
