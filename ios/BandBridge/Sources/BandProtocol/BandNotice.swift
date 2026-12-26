/// Lo que la pulsera manda sin que se le pida nada. No se descifra: solo sirve para saber que está ahí.
public enum BandNotice {
    public static func matches(_ packet: [UInt8], on channel: BandChannel) -> Bool {
        channel == .small && packet.first == 0x73
    }
}
