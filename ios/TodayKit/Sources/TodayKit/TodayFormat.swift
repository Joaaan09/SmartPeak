import Foundation

/// Textos de «Hoy», iguales que en client/src/features/today/format.ts. Los widgets usan los mismos.
public enum TodayFormat {
    private static let months = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]

    /// 432 → «7h 12m».
    public static func duration(_ minutes: Int) -> String {
        "\(minutes / 60)h \(twoDigits(minutes % 60))m"
    }

    /// Minutos desde la medianoche → «23:41».
    public static func clock(_ minute: Int) -> String {
        "\(twoDigits(minute / 60 % 24)):\(twoDigits(minute % 60))"
    }

    /// Décimas de grado → «36,5».
    public static func degrees(_ tenths: Int) -> String {
        "\(tenths / 10),\(tenths % 10)"
    }

    /// Como en la web: el punto de los miles solo a partir de 10.000.
    public static func count(_ value: Int) -> String {
        guard value >= 10_000 else { return "\(value)" }
        let rest = String(value % 1000)
        return "\(value / 1000).\(String(repeating: "0", count: 3 - rest.count))\(rest)"
    }

    /// La meta de pasos en corto: «10 k», «7,5 k».
    public static func goal(_ steps: Int) -> String {
        let tenths = steps / 100
        return tenths % 10 == 0 ? "\(tenths / 10) k" : "\(tenths / 10),\(tenths % 10) k"
    }

    /// El pie de una tarjeta: «media · hoy», o por qué no hay cifra.
    public static func caption(_ kind: String, day: Date?, unread: Bool, now: Date, calendar: Calendar = .current) -> String {
        if let day { return "\(kind) · \(self.day(day, now: now, calendar: calendar))" }
        return unread ? "no se pudo leer" : "sin dato"
    }

    public static func isToday(_ day: Date, now: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(day, inSameDayAs: now)
    }

    /// «hoy», «ayer» o «23 dic».
    public static func day(_ day: Date, now: Date, calendar: Calendar = .current) -> String {
        if isToday(day, now: now, calendar: calendar) { return "hoy" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "ayer"
        }
        let parts = calendar.dateComponents([.day, .month], from: day)
        return "\(parts.day ?? 0) \(months[(parts.month ?? 1) - 1])"
    }

    /// Como `day`, pero la noche que termina hoy es «anoche».
    public static func night(_ day: Date, now: Date, calendar: Calendar = .current) -> String {
        isToday(day, now: now, calendar: calendar) ? "anoche" : self.day(day, now: now, calendar: calendar)
    }

    /// «ahora mismo», «hace 12 min», «hace 3 h», «hace 2 d».
    public static func timeAgo(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 45 { return "ahora mismo" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "hace \(minutes) min" }
        let hours = Int((Double(minutes) / 60).rounded())
        if hours < 24 { return "hace \(hours) h" }
        return "hace \(Int((Double(hours) / 24).rounded())) d"
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
