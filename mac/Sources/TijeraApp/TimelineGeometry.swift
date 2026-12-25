import TijeraCore

/// Conversión entre tiempo y posición horizontal, con acercamiento y desplazamiento.
struct TimelineGeometry: Equatable {
    let duration: Double
    let width: Double
    let zoom: Double
    /// Tiempo situado en el borde izquierdo.
    let offset: Double

    init(duration: Double, width: Double, zoom: Double, offset: Double) {
        self.duration = max(duration, 0)
        self.width = max(width, 1)
        self.zoom = max(zoom, 1)
        self.offset = min(max(offset, 0), self.duration - self.duration / self.zoom)
    }

    var visibleDuration: Double { duration / zoom }

    func x(for time: Double) -> Double {
        duration > 0 ? (time - offset) / visibleDuration * width : 0
    }

    func time(at x: Double) -> Double {
        min(max(offset + x / width * visibleDuration, 0), duration)
    }

    /// Acerca dejando quieto el instante que hay en `x`.
    func zoomed(by factor: Double, around x: Double) -> TimelineGeometry {
        // Como mucho, un segundo a lo ancho de la vista.
        let zoom = min(max(self.zoom * factor, 1), max(duration, 1))
        return TimelineGeometry(duration: duration, width: width, zoom: zoom, offset: time(at: x) - x / width * duration / zoom)
    }

    func scrolled(by points: Double) -> TimelineGeometry {
        TimelineGeometry(duration: duration, width: width, zoom: zoom, offset: offset + points / width * visibleDuration)
    }

    func revealing(_ time: Double) -> TimelineGeometry {
        if time >= offset, time <= offset + visibleDuration { return self }
        return TimelineGeometry(duration: duration, width: width, zoom: zoom, offset: time - visibleDuration / 4)
    }
}

extension TimelineGeometry { func part(of range: TimeRange, at x: Double) -> TimeRange.Part? { nil } }
