import Foundation

/// A ready-made mapping for one model of controller.
public struct ControllerPreset: Identifiable, Sendable {
    public var id: String
    /// As the maker writes it, e.g. "Pioneer DJ DDJ-FLX4".
    public var name: String
    /// Pieces of the name the device gives itself over MIDI, in lower case.
    /// One of them appearing in it is enough.
    var deviceNames: [String]
    /// Someone has played with this mapping on the real controller.
    public var isTested: Bool
    var make: @Sendable () -> ControllerMapping

    public var mapping: ControllerMapping { make() }

    public func matches(device: String) -> Bool {
        let device = device.lowercased()
        return deviceNames.contains { device.contains($0) }
    }

    /// The preset for a device, from the name it gives itself.
    public static func preset(forDevice device: String) -> ControllerPreset? {
        all.first { $0.matches(device: device) }
    }

    public static func preset(named name: String) -> ControllerPreset? {
        all.first { $0.name == name }
    }
}

extension ControllerPreset {
    /// Every ready-made mapping. Only the Hercules has been played on the
    /// real controller; the others come from MIDI charts and other mappings.
    public static let all: [ControllerPreset] = [
        ControllerPreset(
            id: "hercules-inpulse-300", name: "Hercules DJControl Inpulse 300",
            deviceNames: ["inpulse 300"], isTested: true, make: { .herculesInpulse300 }
        ),
        ControllerPreset(
            id: "pioneer-ddj-flx4", name: "Pioneer DJ DDJ-FLX4",
            deviceNames: ["ddj-flx4", "ddj flx4"], isTested: false, make: { .pioneerDDJFLX4 }
        ),
        ControllerPreset(
            id: "pioneer-ddj-400", name: "Pioneer DJ DDJ-400",
            deviceNames: ["ddj-400", "ddj 400"], isTested: false, make: { .pioneerDDJ400 }
        ),
        ControllerPreset(
            id: "numark-mixtrack-pro-fx", name: "Numark Mixtrack Pro FX",
            deviceNames: ["mixtrack pro fx"], isTested: false, make: { .numarkMixtrackProFX }
        ),
        ControllerPreset(
            id: "numark-mixtrack-platinum-fx", name: "Numark Mixtrack Platinum FX",
            deviceNames: ["mixtrack platinum fx"], isTested: false, make: { .numarkMixtrackPlatinumFX }
        ),
        ControllerPreset(
            id: "reloop-ready", name: "Reloop Ready",
            deviceNames: ["reloop ready"], isTested: false, make: { .reloopReady }
        ),
        ControllerPreset(
            id: "reloop-buddy", name: "Reloop Buddy",
            deviceNames: ["reloop buddy"], isTested: false, make: { .reloopBuddy }
        ),
    ]
}
