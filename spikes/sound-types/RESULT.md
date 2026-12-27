# Prueba de tipos de sonido y de personas (27 de diciembre de 2026)

Hecha en Macs de GitHub (`macos-26`, sin GPU real) con escenas simuladas de 36 s. Ejecuciones 52043200376, 52045316371, 52048159861 y 52048984746.

## Tipos de sonido: TIGER-DnR

**Conversión.** Funciona en cinco piezas por red (`front`, `across`, `along`, `join`, `back`), diferencia de -61 dB o mejor con el original. Entera, coremltools 9 la convierte mal (-4 dB) aunque cada pieza salga bien, y en 16 bits `across` falla y `along` se cierra: van en 32 bits, menos `back`. Las tres redes pesan 19,7 MB; una sola, 6,6 MB.

**Una red basta.** Cada una da los tres tipos y las tres dan lo mismo (0,1 dB de diferencia). Se usa la de gente, sobre el sonido original y no sobre el resto sin voz, y su salida solo como proporción.

| Una red, sobre el original | Música con mucho eco | Música cerca |
|---|---|---|
| Palabras de la voz principal en cada pista | 0 de 24 | 0 de 24 |
| Fondo (música + ambiente), fidelidad | 7,1 dB (hoy 2,3) | 6,6 dB |
| Cambio de nivel del fondo mientras alguien habla | 0 dB (hoy, 21 dB más bajo) | sin medir |
| Música, fidelidad | **1,3 dB** | 7,0 dB |
| Ambiente, fidelidad | **1,7 dB** | **4,2 dB** |

En la habitación tranquila con teclas, los ruidos quedan a 12,5 dB y la voz en ellos a -56 dB.

**Puertas del plan.** Se cumplen las palabras y la suma (0,8 dB de media por medio segundo, aunque el peor llega a 7). **No se cumplen** los 5 dB de música y ruidos, ni la velocidad: 0,25x en ese Mac virtual. La velocidad en un Mac de verdad está sin medir.

**Qué confunde.** Sola, cada cosa va a su sitio. Mezcladas, la música seca queda en Música en un 95 % y la que llega con mucho eco en un 28 %; el resto cae en ruidos. El murmullo va siempre entero a ruidos. Por eso «gente» no puede ser una pista: murmullos, risas y vasos forman una sola, «Ambiente».

## Personas: FluidAudio 0.18.8 y Community-1

96 % de acierto en el tiempo en que habla una sola persona, las dos identificadas, 1,3 s para 36 s de sonido, 21 MB de modelos. Apareció una tercera persona falsa de 2,6 s, casi seguro un sonido que dejó pasar el aislador: hay que descartar las muy breves.

## Alternativas, sin probar

- HTDemucs en Core ML (MIT): solo mejora la música. De 105 a 400 MB según la conversión.
- Bandit v2 (CC BY-SA 4.0): unos 80 MB por tipo.
