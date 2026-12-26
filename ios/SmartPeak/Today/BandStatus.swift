import BandBridge
import BandProtocol

/// El estado de la lectura en palabras. Los fallos dicen lo mismo que en la pantalla de datos en bruto (BandView).
enum BandStatus {
    /// Texto corto mientras lee; `nil` si no está leyendo.
    static func progress(for state: BandClient.State) -> String? {
        switch state {
        case .searching: return "Buscando la pulsera…"
        case .connecting: return "Conectando…"
        case .reading: return "Leyendo los datos…"
        case .idle, .finished, .failed: return nil
        }
    }

    /// Lo que merece una tarjeta aparte.
    static func message(for state: BandClient.State) -> String? {
        switch state {
        case .searching: return "Buscando la pulsera… Puede tardar hasta dos minutos."
        case .failed(let failure): return message(for: failure)
        case .finished(let reading):
            if reading.clockMismatch == true { return clockMismatch }
            return reading.unread == nil ? nil : "Lectura hecha, pero falta algún dato."
        case .idle, .connecting, .reading: return nil
        }
    }

    static let clockMismatch = "La fecha de la pulsera no coincide con la del móvil y no se ha leído. "
        + "Si se repite, abre KSIX Ring una vez para ponerla en hora."

    private static func message(for failure: BandClient.Failure) -> String {
        switch failure {
        case .bluetoothOff: return "El Bluetooth está apagado. Enciéndelo y vuelve a intentarlo."
        case .notAuthorized: return "SmartPeak no tiene permiso de Bluetooth. Actívalo en Ajustes > Privacidad y seguridad > Bluetooth."
        case .unsupported: return "Este dispositivo no se puede leer."
        case .notFound: return "No encuentro la pulsera. Acércala al móvil y cierra KSIX Ring."
        case .connectionLost: return "Se ha cortado la conexión. Vuelve a intentarlo."
        case .badResponse: return "La pulsera no ha respondido bien. Vuelve a intentarlo."
        }
    }
}
