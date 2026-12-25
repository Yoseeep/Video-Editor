# Aislador de voz de macOS: resultado

Prueba del 25 de diciembre de 2026 en un Mac de GitHub (`macos-26`, chip de Apple), con voces sintéticas en español y un fondo 15 dB por debajo de la voz.

| Medida | Ruido constante | Murmullos | Hacía falta |
|---|---|---|---|
| Bajada del fondo en las pausas | 85 dB | 16 y 20 dB | 15 dB |
| Cambio de volumen de la voz | 0,2 dB | 0,1 dB | sin límite fijado |
| Desfase tras compensar el retardo (4440 muestras) | 0 | 0 | 0 |
| Error al sumar voz y fondo | inapreciable | inapreciable | reconstruir el original |
| Velocidad | 58 veces la real | 53 veces la real | sin límite fijado |

**Sirve** para la etapa 3. Los murmullos se quedan cerca del mínimo: bajan claramente, pero no desaparecen.

Dos pistas se reprodujeron a la vez y cambiar el volumen de una no detuvo ni reinició la reproducción. Que el cambio se oiga en el acto está por comprobar en un Mac con altavoces, igual que la calidad con grabaciones reales.
