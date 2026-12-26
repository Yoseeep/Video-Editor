# Video-Editor

**Tijera** (nombre provisional) es un editor de vídeo que encuentra los silencios, te los enseña y corta solo los que apruebas. También pone subtítulos automáticos que puedes corregir, separa la voz del ruido de fondo y permite regrabar una palabra. Los vídeos no salen de tu ordenador.

- **App de Mac:** en construcción, en [`mac/`](mac). [Cómo instalarla y quitarla](docs/instalar.md).
- **Próximo:** la versión web.

El [diseño](docs/superpowers/specs/2026-12-24-editor-video-design.md) explica qué hace y por qué.

## Desarrollo

```sh
swift test --package-path mac        # pruebas
mac/scripts/bundle.sh out            # crea out/Tijera.app
```

Los formatos que macOS no abre se convierten con FFmpeg (LGPL), que la app descarga solo si hace falta. Se compila en [`converter.yml`](.github/workflows/converter.yml) y su código fuente se publica junto al binario.
