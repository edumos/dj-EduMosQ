#if canImport(CoreMIDI)
import CoreMIDI
import Foundation

/// Talks to every MIDI device attached to the system: receives from all
/// sources, sends to all destinations, and follows devices coming and going.
public final class MIDIConnection: @unchecked Sendable {
    /// Incoming messages, delivered on the main queue.
    public var onMessages: (([MIDIMessage]) -> Void)?
    /// Names of the connected sources whenever they change, on the main queue.
    public var onSourcesChanged: (([String]) -> Void)?

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var outputPort = MIDIPortRef()
    private var isStarted = false

    public init() {}

    deinit {
        if client != 0 { MIDIClientDispose(client) }
    }

    /// Returns false if the MIDI system is unavailable.
    @discardableResult
    public func start() -> Bool {
        guard !isStarted else { return true }

        var status = MIDIClientCreateWithBlock("EduMosQ" as CFString, &client) { [weak self] notification in
            guard notification.pointee.messageID == .msgSetupChanged else { return }
            DispatchQueue.main.async { self?.connectSources() }
        }
        guard status == noErr else { return false }

        status = MIDIInputPortCreateWithProtocol(client, "Entrada" as CFString, ._1_0, &inputPort) {
            [weak self] eventList, _ in
            let messages = MIDIConnection.messages(in: eventList)
            guard !messages.isEmpty else { return }
            DispatchQueue.main.async { self?.onMessages?(messages) }
        }
        guard status == noErr else { return false }
        guard MIDIOutputPortCreate(client, "Salida" as CFString, &outputPort) == noErr else { return false }

        isStarted = true
        connectSources()
        return true
    }

    /// Connecting a source twice is harmless, so this simply connects them all.
    private func connectSources() {
        var names: [String] = []
        for index in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(index)
            guard source != 0 else { continue }
            MIDIPortConnectSource(inputPort, source, nil)
            names.append(Self.name(of: source))
        }
        onSourcesChanged?(names)
    }

    private static func name(of object: MIDIObjectRef) -> String {
        var name: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(object, kMIDIPropertyDisplayName, &name) == noErr, let name else {
            return "Dispositivo MIDI"
        }
        return name.takeRetainedValue() as String
    }

    /// Walks the packets by hand: each one is variable-length, so they must be
    /// read where they lie rather than copied as fixed-size structs.
    private static func messages(in eventList: UnsafePointer<MIDIEventList>) -> [MIDIMessage] {
        guard let packetOffset = MemoryLayout<MIDIEventList>.offset(of: \.packet),
              let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.words)
        else { return [] }

        var result: [MIDIMessage] = []
        var packet = UnsafeRawPointer(eventList).advanced(by: packetOffset)
            .assumingMemoryBound(to: MIDIEventPacket.self)
        for _ in 0..<eventList.pointee.numPackets {
            let count = Int(packet.pointee.wordCount)
            let words = UnsafeRawPointer(packet).advanced(by: wordsOffset)
            for index in 0..<count {
                let word = words.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
                if let message = MIDIMessage(universalPacketWord: word) { result.append(message) }
            }
            packet = UnsafePointer(MIDIEventPacketNext(packet))
        }
        return result
    }

    /// Sends to every destination, e.g. to switch a controller's lights.
    public func send(_ messages: [MIDIMessage]) {
        guard isStarted, !messages.isEmpty else { return }
        let destinations = (0..<MIDIGetNumberOfDestinations()).map(MIDIGetDestination).filter { $0 != 0 }
        guard !destinations.isEmpty else { return }

        // An event list holds 64 words; send in batches well under that.
        var start = 0
        while start < messages.count {
            let batch = messages[start..<min(start + 32, messages.count)]
            start += batch.count

            var list = MIDIEventList()
            var packet = MIDIEventListInit(&list, ._1_0)
            for message in batch {
                var word = message.universalPacketWord
                packet = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &word)
            }
            for destination in destinations {
                MIDISendEventList(outputPort, destination, &list)
            }
        }
    }
}
#endif
