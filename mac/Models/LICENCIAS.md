# Modelos que lleva Tijera

## Tipos de sonido: TIGER-DnR

`tipos-entrada`, `tipos-vuelta` y `tipos-salida` son la red «dialog» de [TIGER-DnR](https://huggingface.co/JusperLee/TIGER-DnR), de Mohan Xu, Kai Li, Guo Chen y Xiaolin Hu ([TIGER, 2024](https://arxiv.org/abs/2410.01469)), revisión `b7a59560bbca10febbcd46fb01600f868e587f57`.

Licencia de los pesos: Apache 2.0, en `LICENCIA-APACHE-2.0.txt`. Código original: [JusperLee/TIGER](https://github.com/JusperLee/TIGER).

**Cambios:** pasada a Core ML en tres trozos, con las convoluciones de una dimensión agrupadas en dos y parte de los números en 16 bits. Se hace con `spikes/sound-types/convert.py`.

## Lo que se descarga aparte

- **Personas:** [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8 (Apache 2.0) con los modelos [speaker-diarization-coreml](https://huggingface.co/FluidInference/speaker-diarization-coreml), hechos a partir de [pyannote Community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) (CC BY 4.0).
- **Música:** [HTDemucs](https://github.com/facebookresearch/demucs), de Alexandre Défossez y Meta (MIT). **Cambios:** solo el centro de la red, pasado a Core ML en 16 bits, con la suma de batería, bajo y otros. Se hace con `mac/scripts/models/musica.py`.
