import BandProtocol
import Foundation

/// Un aviso en el móvil. Sin `date`, ahora.
public struct Notice: Equatable {
    public let title: String
    public let body: String
    public let date: Date?
}

public struct AlertAction: Equatable {
    public enum Kind: String {
        case signature, battery, steps
    }

    public let kind: Kind
    /// Sustituye al que hubiera pendiente de este tipo; `nil` solo lo quita.
    public let notice: Notice?
}

public enum StepsGoal {
    public static let standard = 10_000
    public static let range = 3_000...20_000
    public static let step = 500
}

/// La firma gratuita caduca a los 7 días y hay que volver a instalar la app.
public enum SigningProfile {
    /// Avisa con este margen.
    public static let warning: TimeInterval = 24 * 3600

    /// `embedded.mobileprovision` es un archivo firmado que lleva dentro, en claro, un plist en XML.
    public static func expirationDate(in profile: Data) -> Date? {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.upperBound..<profile.endIndex) else { return nil }
        let plist = try? PropertyListSerialization.propertyList(from: profile.subdata(in: start.lowerBound..<end.upperBound), format: nil)
        return (plist as? [String: Any])?["ExpirationDate"] as? Date
    }
}

/// La descarga en curso de la pulsera: un aviso al 20 % por cada ciclo.
public struct BatteryLog: Codable, Equatable {
    public struct Sample: Codable, Equatable {
        public let date: Date
        public let level: Int
    }

    public static let lowLevel = 20
    /// Una subida así es una carga, no un baile de la medida.
    static let chargeRise = 5
    /// Lo mínimo para estimar el ritmo de gasto.
    static let minimumSpan: TimeInterval = 6 * 3600
    static let minimumDrop = 5

    public private(set) var first: Sample?
    public private(set) var lowest: Int?
    public private(set) var warned = false
    public private(set) var scheduledFor: Date?

    public init() {}

    /// `canNotify`: sin permiso se apunta la medida pero no se da por avisado.
    public mutating func record(level: Int, at date: Date, canNotify: Bool) -> AlertAction? {
        // El aviso programado ya ha saltado.
        if let scheduledFor, scheduledFor <= date {
            warned = true
            self.scheduledFor = nil
        }
        if let lowest, level >= lowest + Self.chargeRise {
            first = nil
            self.lowest = nil
            warned = false
        }
        let start = first ?? Sample(date: date, level: level)
        first = start
        lowest = min(lowest ?? level, level)

        guard canNotify, !warned else { return nil }
        if level <= Self.lowLevel {
            warned = true
            scheduledFor = nil
            return action(Notice(title: "Pulsera con poca batería", body: "Queda un \(level) %. Ponla a cargar.", date: nil))
        }
        let elapsed = date.timeIntervalSince(start.date)
        let drop = start.level - level
        guard elapsed >= Self.minimumSpan, drop >= Self.minimumDrop else {
            scheduledFor = nil
            return action(nil)
        }
        let estimate = date.addingTimeInterval(elapsed / Double(drop) * Double(level - Self.lowLevel))
        scheduledFor = estimate
        return action(Notice(
            title: "Pulsera con poca batería", body: "Debe de estar cerca del \(Self.lowLevel) %. Ponla a cargar.", date: estimate
        ))
    }

    private func action(_ notice: Notice?) -> AlertAction {
        AlertAction(kind: .battery, notice: notice)
    }
}

/// Lo que hay que recordar para no repetir avisos. La app lo guarda entre lecturas.
public struct AlertState: Codable, Equatable {
    public private(set) var battery = BatteryLog()
    /// Día (`aaaa-mm-dd`) del último aviso de pasos.
    public private(set) var stepsDay: String?
    /// Caducidad para la que ya hay aviso, programado o dado.
    public private(set) var signatureExpiry: Date?

    public init() {}

    /// El permiso se pide con la app delante y algo leído, aunque a la lectura le falte algo.
    public static func shouldAskPermission(after reading: BandSnapshot?, isActive: Bool) -> Bool {
        isActive && reading != nil
    }

    /// Qué avisos poner o quitar. `reading` es una lectura recién hecha, o `nil` al abrir la app.
    public mutating func update(
        reading: BandSnapshot?, stepsGoal: Int, signingExpires: Date?, canNotify: Bool, now: Date, calendar: Calendar = .current
    ) -> [AlertAction] {
        var actions: [AlertAction] = []
        if let level = reading?.battery, let readAt = reading?.readAt,
           let action = battery.record(level: level, at: readAt, canNotify: canNotify) {
            actions.append(action)
        }
        guard canNotify else { return actions }

        if let steps = reading?.steps, calendar.isDate(steps.day, inSameDayAs: now), steps.total >= stepsGoal {
            let today = History.key(for: now, calendar: calendar)
            if stepsDay != today {
                stepsDay = today
                actions.append(AlertAction(kind: .steps, notice: Notice(
                    title: "Meta de pasos conseguida", body: "Hoy llevas \(TodayFormat.count(steps.total)) pasos.", date: nil
                )))
            }
        }

        if let expires = signingExpires, expires > now {
            let warnAt = expires.addingTimeInterval(-SigningProfile.warning)
            // Antes del día se programa (cada vez, por si se ha perdido); ya dentro, se avisa una sola vez.
            if warnAt > now || signatureExpiry != expires {
                signatureExpiry = expires
                actions.append(AlertAction(kind: .signature, notice: Notice(
                    title: "SmartPeak está a punto de caducar",
                    body: "Queda un día de firma o menos. Instálala otra vez encima para no perder el histórico.",
                    date: warnAt > now ? warnAt : nil
                )))
            }
        }
        return actions
    }
}
