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

## HTDemucs para la música (28 de diciembre, a petición de Jose Manuel)

Ejecución 52187721929, con el modelo original en PyTorch, en las mismas dos escenas. Música = batería + bajo + otros, sacados del sonido original; ambiente = el fondo de TIGER menos esa música. TIGER sigue haciendo falta para quitar la voz del fondo.

| Fidelidad | Mucho eco: TIGER | Mucho eco: HTDemucs | Cerca: TIGER | Cerca: HTDemucs |
|---|---|---|---|---|
| Música | 1,3 dB | **5,6 dB** | **7,0 dB** | 5,6 dB |
| Ambiente | 1,7 dB | **3,1 dB** | **4,2 dB** | 2,9 dB |
| Música que se queda en su pista | -7 dB | -1 dB | -1 dB | -1 dB |
| Ambiente que se cuela en la música | -21 dB | -9 dB | -20 dB | -9 dB |

Ninguna palabra de la voz principal en ninguna pista. Aplicarlo al fondo ya sin voz, o solo al ambiente de TIGER, sale peor (2,1 a 3,8 dB).

**Velocidad:** 0,8 a 1x en PyTorch, sin GPU. **Sin comprobar:** la versión de 105 MB para el chip de Apple ([jenila-ai](https://huggingface.co/jenila-ai/htdemucs-coreml)) se cierra en el Mac virtual de GitHub, sin causa averiguada; otra conversión (FP32) baja 287 MB. Si se elige, lo primero es que cargue en un Mac de verdad.

## Conversiones definitivas (28 de diciembre)

Con esto quedan anticuadas las cinco piezas de TIGER y la duda sobre HTDemucs. Ejecuciones 52193338111, 52194331583 y 52194853259.

**TIGER** (`sorter.py`, `convert.py`): reescrito con convoluciones anchas de dos dimensiones, -129 dB frente al original. Son tres piezas: entrada (32 bits), vuelta (16 bits, se pasa 8 veces) y salida (16 bits), 5 MB en total. El error de los 16 bits en lo que suena queda entre -51 y -62 dB, inaudible. Tarda unos 12 a 15 s por cada tramo de 12 s en el Mac virtual sin GPU, que avanza 8 s; la primera versión tardaba más del doble.

**HTDemucs** (`mac/scripts/models/musica.py`): conversión propia del centro de la red, -121 dB frente al original. Carga sin cerrarse en CPU, GPU y todas las unidades.

| | Peso | Diferencia con el original | Tiempo por tramo de 7,8 s, sin GPU |
|---|---|---|---|
| 16 bits | 89 MB | -34 dB | 1,0 s |
| Pesos en 8 bits y cálculo en 16 | 45 MB | -23 dB | 0,85 s |

## Alternativa sin probar

- Bandit v2 (CC BY-SA 4.0): unos 80 MB por tipo.
