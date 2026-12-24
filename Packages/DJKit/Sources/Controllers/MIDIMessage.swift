import Foundation

/// A MIDI channel message of the kinds DJ controllers send: buttons as notes,
/// knobs, faders and jog wheels as control changes.
public struct MIDIMessage: Hashable, Sendable {
    public enum Kind: UInt8, Sendable {
        case noteOff = 0x8
        case noteOn = 0x9
        case controlChange = 0xB
    }

    public var kind: Kind
    /// 0…15.
    public var channel: UInt8
    /// Note or controller number, 0…127.
    public var number: UInt8
    /// Velocity or controller value, 0…127.
    public var value: UInt8

    public init(kind: Kind, channel: UInt8, number: UInt8, value: UInt8) {
        self.kind = kind
        self.channel = channel & 0x0F
        self.number = number & 0x7F
        self.value = value & 0x7F
    }

    /// From status and data bytes. `nil` for other kinds of message.
    public init?(status: UInt8, data1: UInt8, data2: UInt8) {
        guard let kind = Kind(rawValue: status >> 4), data1 < 0x80, data2 < 0x80 else { return nil }
        self.init(kind: kind, channel: status & 0x0F, number: data1, value: data2)
    }

    /// From one word of a Universal MIDI Packet stream in the MIDI 1.0
    /// protocol. `nil` unless it is a MIDI 1.0 channel voice message we handle.
    public init?(universalPacketWord word: UInt32) {
        guard word >> 28 == 0x2 else { return nil }
        self.init(
            status: UInt8((word >> 16) & 0xFF), data1: UInt8((word >> 8) & 0xFF), data2: UInt8(word & 0xFF)
        )
    }

    public var status: UInt8 { kind.rawValue << 4 | channel }

    public var universalPacketWord: UInt32 {
        0x2000_0000 | UInt32(status) << 16 | UInt32(number) << 8 | UInt32(value)
    }

    /// A button going down: a note-on with a velocity above zero.
    public var isPress: Bool { kind == .noteOn && value > 0 }

    /// Messages in a raw MIDI 1.0 byte stream, with running status. Bytes of
    /// messages we do not handle are skipped.
    public static func parse(bytes: [UInt8]) -> [MIDIMessage] {
        var result: [MIDIMessage] = []
        var status: UInt8 = 0
        var data: [UInt8] = []
        for byte in bytes {
            if byte >= 0xF8 { continue } // realtime bytes may appear anywhere
            if byte >= 0x80 {
                status = byte
                data.removeAll(keepingCapacity: true)
                continue
            }
            guard status != 0, status < 0xF0 else { continue }
            data.append(byte)
            let needed = (status >> 4 == 0xC || status >> 4 == 0xD) ? 1 : 2
            guard data.count == needed else { continue }
            if needed == 2, let message = MIDIMessage(status: status, data1: data[0], data2: data[1]) {
                result.append(message)
            }
            data.removeAll(keepingCapacity: true)
        }
        return result
    }
}

/// Identifies one physical control: a note (button, pad) or a controller
/// (knob, fader, wheel) on a channel.
public struct ControlID: Hashable, Codable, Sendable {
    public var isNote: Bool
    public var channel: UInt8
    public var number: UInt8

    public init(isNote: Bool, channel: UInt8, number: UInt8) {
        self.isNote = isNote
        self.channel = channel
        self.number = number
    }

    public static func note(_ channel: UInt8, _ number: UInt8) -> ControlID {
        ControlID(isNote: true, channel: channel, number: number)
    }

    public static func controller(_ channel: UInt8, _ number: UInt8) -> ControlID {
        ControlID(isNote: false, channel: channel, number: number)
    }

    public init(_ message: MIDIMessage) {
        self.init(isNote: message.kind != .controlChange, channel: message.channel, number: message.number)
    }

    /// For showing in the interface, e.g. "Nota 7, canal 2".
    public var label: String {
        "\(isNote ? "Nota" : "CC") \(number), canal \(channel + 1)"
    }
}
