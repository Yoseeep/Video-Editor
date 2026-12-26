# Voz que queda en el fondo: resultado

Prueba del 26 de diciembre de 2026 en un Mac de GitHub, con una voz real y tres sintéticas, eco de habitación añadido y, en tres de las cuatro, teclas de verdad ([ESC-50](https://github.com/karolpiczak/ESC-50)).

El fondo era el original menos la voz aislada. Con eco, en él quedaba voz solo 9 a 16 dB por debajo de la original. Pasar el aislador otra vez por el fondo quitaba 1 o 2 dB.

`BackgroundCleaner` compara el fondo con la voz, frecuencia a frecuencia, y deja pasar los golpes secos:

| | Voz en el fondo | Sonidos del fondo |
|---|---|---|
| Voz real, teclas | 10,6 dB menos | 1,3 dB menos en las teclas |
| Mónica, teclas | 13,5 dB menos | 3,8 dB menos en las teclas |
| Otra voz, mucho eco, teclas | 10,1 dB menos | 2,8 dB menos en las teclas |
| Mónica, golpes y zumbido | 13,2 dB menos | 5,5 dB menos en los golpes |

La pista de voz no cambia. Con música de fondo, la música baja unos 6 dB mientras se habla. La limpieza va a más de 50 veces la velocidad real.
