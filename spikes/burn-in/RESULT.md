# Subtítulos grabados en la imagen: resultado

Probado el 25-12-2026 en un Mac virtual de GitHub: 18 s de vídeo 1920x1080 a 30 fps, con un corte.

`AVMutableVideoComposition.videoComposition(with:applyingCIFiltersWithHandler:)` **sirve**:

- El texto aparece y desaparece en el momento pedido, también después de un corte.
- Un vídeo girado de móvil sale derecho, con el texto en la parte de abajo de lo que se ve.
- Un vídeo HDR (HLG) sigue siendo HDR. El texto se ve algo menos brillante que en los demás.
- Obliga a volver a codificar. Vertical: 17 s frente a 3 s sin texto. HDR: 7 s frente a menos de 1 s, porque sin texto se copia tal cual. En un Mac real no se ha medido.

Se descarta `AVVideoCompositionCoreAnimationTool`: hay [bloqueos al azar al exportar](https://developer.apple.com/forums/thread/726146) sin solución conocida.
