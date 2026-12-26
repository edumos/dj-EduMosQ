import MusicLibrary
import XCTest

final class BackupTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "BackupTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testRoundTrip() throws {
        var library = Library()
        library.add(Track(fileName: "uno.mp3", title: "Uno"))
        library.add(Track(fileName: "dos.mp3", title: "Dos"))
        let backup = Backup(
            created: Date(timeIntervalSince1970: 1_800_000_000), app: "0.1.0", library: library,
            settings: ["flag": Data([1, 2, 3])]
        )
        let copy = try Backup.decode(backup.encoded())
        XCTAssertEqual(copy, backup)
        XCTAssertEqual(copy.library.tracks.map(\.fileName), ["uno.mp3", "dos.mp3"])
    }

    func testRefusesWhatIsNotABackup() {
        XCTAssertThrowsError(try Backup.decode(Data("hola".utf8))) {
            XCTAssertEqual($0 as? Backup.ReadError, .notABackup)
        }
        XCTAssertThrowsError(try Backup.decode(Data(#"{"version":1,"library":7}"#.utf8))) {
            XCTAssertEqual($0 as? Backup.ReadError, .notABackup)
        }
        XCTAssertThrowsError(try Backup.decode(Data(#"{"version":99}"#.utf8))) {
            XCTAssertEqual($0 as? Backup.ReadError, .tooNew(99))
        }
    }

    func testSettingsComeBackAndOnlyTheKnownOnes() {
        let source = defaults()
        source.set(true, forKey: "keepsScreenAwake")
        source.set(0.25, forKey: "stageScreenDelay")
        source.set([1.5, -2.0], forKey: "graphicEQ")
        source.set("secreto", forKey: "other")
        let keys = ["keepsScreenAwake", "stageScreenDelay", "graphicEQ", "missing"]

        var backup = Backup(created: Date(), library: Library())
        backup.settings = Backup.settings(from: source, keys: keys)
        XCTAssertEqual(Set(backup.settings.keys), ["keepsScreenAwake", "stageScreenDelay", "graphicEQ"])

        // A file that carries a name the app does not expect.
        backup.settings["evil"] = backup.settings["keepsScreenAwake"]
        let target = defaults()
        backup.restoreSettings(to: target, keys: keys)
        XCTAssertEqual(target.object(forKey: "keepsScreenAwake") as? Bool, true)
        XCTAssertEqual(target.double(forKey: "stageScreenDelay"), 0.25)
        XCTAssertEqual(target.array(forKey: "graphicEQ") as? [Double], [1.5, -2.0])
        XCTAssertNil(target.object(forKey: "evil"))
        XCTAssertNil(target.object(forKey: "other"))
    }
}
