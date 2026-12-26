# Pistas de sonido: resultado

Prueba del 26 de diciembre de 2026 en un Mac de GitHub (`macos-26`), con voces sintéticas en español y ruido constante. Completa la de `voice-isolation`, que era mono y corta.

| Medida | Resultado |
|---|---|
| Separar en estéreo | funciona; el ruido baja más de 80 dB en las pausas de los dos canales |
| Retardo del aislador | 6360 muestras en estéreo y 4440 en mono: hay que leerlo cada vez |
| Desfase tras compensarlo y guardar en AAC | 0 muestras, también al final de 30 minutos |
| Velocidad en estéreo | 12 veces la real: 10 minutos de vídeo, unos 50 segundos |
| Memoria | 93 MB, igual con un vídeo corto que con 30 minutos, leyendo por trozos |
| Espacio | 74 MB por 30 minutos, voz y fondo juntos (AAC, 192 kb/s) |
| Voz + fondo frente al original | diferencia 26 dB por debajo, por la compresión: con todo sin tocar conviene usar el original |
| Volumen de una pista por encima del 100 % | funciona: al 200 % suena 6 dB más |
| Tramo borrado con fundidos de 5 ms | silencio total dentro y el resto intacto |
| `tccutil reset Microphone` | falla si macOS no conoce la app: hay que llamarlo antes de moverla a la Papelera |

Sin comprobar: ruido y murmullos de grabaciones reales, que un cambio de volumen se oiga en el acto, y grabar con un micrófono de verdad.
