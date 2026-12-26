import Foundation

/// Cuánto esperar antes de que iOS vuelva a conectar cuando no se está leyendo. Nunca se rinde: si la conexión
/// falla o dura poco, la pausa crece hasta un tope.
public struct ReconnectPolicy: Equatable {
    /// Una conexión que dura menos cuenta como fallida.
    public static let stableAfter: TimeInterval = 60
    /// Segundos de pausa según los fallos seguidos.
    static let delays: [TimeInterval] = [0, 5, 30, 120, 600]

    private var failures = 0

    public init() {}

    public var delay: TimeInterval { Self.delays[min(failures, Self.delays.count - 1)] }

    /// Se ha encendido el Bluetooth o se pide una lectura: se empieza de cero.
    public mutating func reset() {
        failures = 0
    }

    /// `connectedFor`: cuánto ha durado lista, o `nil` si no llegó a estarlo. Un corte pedido por la app no cuenta.
    public mutating func dropped(connectedFor: TimeInterval?, byApp: Bool) {
        guard !byApp else { return }
        if let connectedFor, connectedFor >= Self.stableAfter {
            failures = 0
        } else {
            failures += 1
        }
    }
}
