import Foundation

/// La pulsera cuenta los días («hace N») con su reloj y la app les pone fecha con el del móvil. Cerca de medianoche
/// unos minutos de diferencia bastan para que caigan en el día equivocado.
public enum Midnight {
    /// Minutos a cada lado de las 00:00.
    public static let margin = 15

    public static func isNear(_ date: Date, calendar: Calendar) -> Bool {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        return minute < margin || minute >= 24 * 60 - margin
    }
}
