import Foundation
import XCTest

@testable import Hi75AppSupport
@testable import Hi75Core

/// Whether a text holds a letter that Vietnamese has and English does not.
func hasVietnamese(_ text: String) -> Bool { text.precomposedStringWithCanonicalMapping.contains(where: vietnameseLetters.contains) }

private let vietnameseLetters: Set<Character> = {
    let lower = "àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ"
    return Set(lower + lower.uppercased())
}()

/// The two languages of everything written in Swift. The pages have the same checks in their own
/// `check.mjs` and `check-data.mjs`.
final class LocalizationTests: XCTestCase {
    /// The only files that may hold Vietnamese, or make a text out of literals.
    private let tables = ["Hi75AppSupport/AppStrings.swift", "Hi75Core/Strings.swift"]

    /// Texts that are the same in both languages, and are meant to be.
    private let sameInBoth: Set = ["Model: Hi75C Pro (#)", "Bluetooth", "2.4G"]

    private var package: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func swiftSources() throws -> [String: String] {
        let root = package.appendingPathComponent("Sources")
        var result: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) where path.hasSuffix(".swift") {
            result[path] = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        return result
    }

    // MARK: The source

    /// Comments count too: there is no reason for Vietnamese outside the tables.
    func testVietnameseIsOnlyInTheTables() throws {
        let sources = try swiftSources()
        XCTAssertGreaterThanOrEqual(sources.count, 72, "control: the scan sees all of Sources")
        XCTAssertEqual(Set(sources.keys.map { $0.components(separatedBy: "/")[0] }), ["Hi75App", "Hi75AppSupport", "Hi75Core", "Hi75USB", "hi75ctl"])
        var found: [String: Int] = [:]
        for (path, text) in sources {
            for (index, line) in text.components(separatedBy: "\n").enumerated() where hasVietnamese(line) {
                found[path, default: 0] += 1
                if !tables.contains(path) { XCTFail("Sources/\(path):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))") }
            }
        }
        XCTAssertGreaterThan(found["Hi75Core/Strings.swift", default: 0], 180, "control: the scan finds Vietnamese")
        XCTAssertGreaterThan(found["Hi75AppSupport/AppStrings.swift", default: 0], 30, "control")
    }

    /// A text is made of literals in a table and nowhere else, and never read in the language of the Mac.
    func testTextsAreMadeInTheTables() throws {
        for (path, text) in try swiftSources() where !tables.contains(path) && path != "Hi75Core/Language.swift" {
            XCTAssertNil(text.range(of: #"\(\s*vi:"#, options: .regularExpression), "\(path) makes a text of its own")
            // Without its values, a verbatim literal has no words left.
            for match in try matches(#"verbatim: "((?:\\\(.*\)|[^"\\])*)""#, in: text) {
                let rest = match.replacingOccurrences(of: #"\\\(.*\)"#, with: "", options: .regularExpression)
                XCTAssertNil(rest.range(of: "[a-z]", options: .regularExpression), "\(path): \(match)")
            }
        }
        for banned in ["localizedDescription", "errorDescription"] {
            let users = try swiftSources().filter { $0.value.replacingOccurrences(of: "//.*", with: "", options: .regularExpression).contains(banned) }
            XCTAssertEqual(users.keys.sorted(), [], banned)
        }
        XCTAssertEqual(try matches(#"verbatim: "((?:\\\(.*\)|[^"\\])*)""#, in: #"x(verbatim: "a \(b)")"#), [#"a \(b)"#], "control")
    }

    /// The compiler sees to it that both languages are there. This sees to it that they say the same.
    func testBothLanguagesTakeTheSameValues() throws {
        let sources = try swiftSources()
        var total = 0
        var same: Set<String> = []
        for path in tables {
            let text = try XCTUnwrap(sources[path])
            let entries = TableEntry.all(in: text)
            XCTAssertEqual(entries.count, try matches(#"(LocalizedText\(\s*vi:)"#, in: text).count, "\(path): an entry could not be read")
            total += entries.count
            for entry in entries {
                let place = "\(path): \(entry.vi.text.prefix(60))"
                XCTAssertFalse(entry.vi.isBlank || entry.en.isBlank, place)
                XCTAssertFalse(hasVietnamese(entry.en.text), "\(place): Vietnamese in the English text")
                XCTAssertNil(entry.en.text.range(of: "[a-z]'[a-z]|(?i)colour|!", options: .regularExpression), "\(place): not our English")
                XCTAssertEqual(entry.vi.values(of: ".vi"), entry.en.values(of: ".en"), place)
                for (literal, other) in [(entry.vi, ".en"), (entry.en, ".vi")] {
                    XCTAssertFalse(literal.values.contains { $0.hasSuffix(other) }, "\(place): a value in the other language")
                }
                XCTAssertEqual(entry.vi.outerSpace, entry.en.outerSpace, place)
                if entry.vi.text == entry.en.text, !entry.vi.values.contains(where: { $0.hasSuffix(".vi") }) { same.insert(entry.vi.text) }
            }
        }
        XCTAssertGreaterThan(total, 200, "control")
        XCTAssertEqual(same, sameInBoth)
    }

    private func matches(_ pattern: String, in text: String) throws -> [String] {
        try NSRegularExpression(pattern: pattern).matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            String(text[Range($0.range(at: 1), in: text)!])
        }
    }

    // MARK: Errors

    /// `BridgeTests.everyError` is known to be complete. Every value in an error is in both texts.
    func testEveryErrorSpeaksBothLanguages() {
        func values(_ any: Any) -> [LocalizedText] {
            switch any {
            case let text as LocalizedText: return [text]
            case let text as String: return [LocalizedText(verbatim: text)]
            case let number as Int: return [LocalizedText(verbatim: String(number))]
            case let byte as UInt8: return [LocalizedText(verbatim: Hex.byte(byte).replacingOccurrences(of: "0x", with: ""))]
            case is ReadCommand: return []
            case let numbers as [Int] where numbers.count > 2: return [numbers[0], numbers[numbers.count - 1]].map { LocalizedText(verbatim: String($0)) }
            case let changes as [ByteChange]: return changes.map { LocalizedText(verbatim: "[\($0.offset)]") }
            default: return Mirror(reflecting: any).children.flatMap { values($0.value) }
            }
        }
        let failures = [true, false].flatMap { restored in
            [[], [ByteChange(offset: 77, before: 1, after: 2), ByteChange(offset: 78, before: 1, after: 2)]].map {
                WriteFailure(restoredOriginal: restored, differences: $0, cause: BridgeTests.trial, backupID: "20260101-000000")
            }
        }
        let errors = BridgeTests.everyError.map(\.error)
            + failures.flatMap { [Hi75Error.writeVerificationFailed($0), .paletteVerificationFailed($0)] }
            + [.outOfRange(field: BridgeTests.trial, value: 14, allowed: [0, 1, 5])]
        var checked = 0
        for error in errors {
            let text = LocalizedText(describing: error)
            XCTAssertNotEqual(text.vi, text.en, "\(error)")
            XCTAssertTrue(hasVietnamese(text.vi), text.vi)
            XCTAssertFalse(hasVietnamese(text.en), text.en)
            for value in values(error) {
                XCTAssertTrue(text.vi.contains(value.vi), "\(value.vi) is missing in: \(text.vi)")
                XCTAssertTrue(text.en.contains(value.en), "\(value.en) is missing in: \(text.en)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 40, "control")
    }

    /// Errors of macOS come in the language of the Mac, so none of that text may be used.
    func testErrorsOfTheSystemAreSaidInBothLanguages() {
        for code in [CocoaError.Code.fileWriteOutOfSpace, .fileWriteNoPermission, .fileReadNoPermission, .fileWriteVolumeReadOnly,
            .fileWriteFileExists, .fileNoSuchFile, .fileReadNoSuchFile, .fileReadUnknown] {
            let error = CocoaError(code, userInfo: [NSFilePathErrorKey: "/a/b.json", NSLocalizedDescriptionKey: "from the system"])
            XCTAssertTrue(hasVietnamese(error.vi), error.vi)
            XCTAssertFalse(hasVietnamese(error.en), error.en)
            for text in [error.vi, error.en] {
                XCTAssertTrue(text.hasPrefix("/a/b.json: "), text)
                XCTAssertFalse(text.contains("from the system"), text)
            }
        }
        XCTAssertThrowsError(try Storage.perform { try Data().write(to: URL(fileURLWithPath: "/nowhere/at/all")) }) {
            XCTAssertTrue($0.en.hasPrefix("File error: /nowhere/at/all: "), $0.en)
        }
    }

    // MARK: Menus

    /// `MainMenu` is in the app target, which tests cannot import; what it is made of is here.
    func testEveryMenuItemHasBothLanguages() throws {
        let source = try XCTUnwrap(swiftSources()["Hi75App/MainMenu.swift"])
        XCTAssertEqual(Set(MenuText.allCases.map(\.text.vi)).count, MenuText.allCases.count)
        for title in MenuText.allCases {
            XCTAssertTrue(hasVietnamese(title.text.vi), title.text.vi)
            XCTAssertFalse(title.text.en.isEmpty || hasVietnamese(title.text.en), title.text.en)
            XCTAssertEqual(try matches(#"(\(\.\#(title),|bar, \.\#(title),)"#, in: source).count, 1, "\(title) is in the menu once")
        }
        // The only literal titles are empty ones, filled in by `setTitles`.
        XCTAssertEqual(Set(try matches(#"[tT]itle: (?:String = )?("[^"]*")"#, in: source)), ["\"\""])
    }

    // MARK: The command line

    private func commandLines(backup: String) -> [[String]] {
        [
            ["--help"], ["status"], ["probe"], ["probe", "--no-backup"], ["watch", "--once-after", "1"], ["watch"], ["learn"],
            ["selftest-write"], ["set", "--effect", "6", "--brightness", "1"], ["keyboard"], ["keyboard-set", "--sleep", "3"],
            ["keyboard-set", "--knob", "0"], ["palette"], ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "102030"],
            ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "102030"], ["palette-restore", "original"], ["backups"],
            ["restore", backup], ["api", "status"],
            // Refused:
            ["nonsense"], ["status", "x"], ["set"], ["set", "--effect"], ["set", "--effect", "x"], ["set", "--color", "9"],
            ["set", "--effect", "14"], ["set", "--effect", "1", "--effect", "1"], ["keyboard-set"], ["palette-set"],
            ["palette-set", "--effect", "1", "--slot", "0", "--rgb", "x"], ["palette-restore"], ["palette-restore", backup],
            ["restore", "../x"], ["restore", "none"], ["probe", "--x"], ["probe", "--backup-dir", "/nowhere"], ["watch", "--interval-ms", "0"],
            ["api"], ["api", "nonsense"], ["api", "status", "[]"], ["api", "status", #"{"a":1}"#], ["api", "setSleepTimer", "{}"],
        ]
    }

    private func transcript(_ language: Language) throws -> String {
        let harness = try Harness()
        harness.language = language
        harness.keyboard = MockKeyboard()
        harness.devices = [.wired]
        try CalibrationStore(url: harness.directory.appendingPathComponent("calibration.json")).save(Fixture.calibration())
        let backup = try Backup.write(
            modelID: 0xA3, config: Fixture.real([10: 2]).block, palette: nil, label: BackupLabel(reason: .manual),
            root: Backup.root(in: harness.directory), date: Fixture.date.addingTimeInterval(-60)).lastPathComponent
        var run: Set<String> = []
        for arguments in commandLines(backup: backup) {
            harness.sleeps = []
            harness.interruptAfterSleeps = 2
            harness.input = ["", "s", ""]
            _ = harness.run(arguments)
            run.insert(arguments[0])
        }
        // With no keyboard, and with one that fails in the middle of a write.
        for fault in [{ $0.ignoresWrites = true }, { $0.writesToCorrupt = 9 }, { $0.unpluggedFromTransfer = 5 }] as [(MockKeyboard) -> Void] {
            let keyboard = MockKeyboard()
            fault(keyboard)
            harness.keyboard = keyboard
            _ = harness.run("selftest-write")
            _ = harness.run("set", "--effect", "3")
            _ = harness.run("palette-set", "--effect", "2", "--slot", "1", "--rgb", "010203")
        }
        harness.openError = Hi75Error.deviceNotFound
        harness.devices = []
        _ = harness.run("status")
        _ = harness.run("keyboard")

        // Every command there is was run.
        let all = Set(try matches(#"(?m)^ {8}case (".*"):$"#, in: try XCTUnwrap(swiftSources()["Hi75Core/Arguments.swift"]))
            .flatMap { $0.components(separatedBy: ", ") }.map { $0.trimmingCharacters(in: ["\""]) })
        XCTAssertGreaterThanOrEqual(all.count, 13)
        XCTAssertEqual(all.subtracting(run), [], "commands this test does not run")
        return (harness.output + harness.errors).joined(separator: "\n")
    }

    func testTheCommandLineSpeaksOneLanguageAtATime() throws {
        for line in try transcript(.en).components(separatedBy: "\n") where !line.hasPrefix("{") && !line.hasPrefix("[") {
            XCTAssertFalse(hasVietnamese(line), line)
        }
        let vietnamese = try transcript(.vi).components(separatedBy: "\n").filter(hasVietnamese)
        XCTAssertGreaterThan(vietnamese.count, 100, "control")
    }

    // MARK: The choice

    func testLanguageWithoutAChoice() {
        for (preferred, expected) in [
            (["vi-VN", "en-US"], Language.vi), (["vi"], .vi), (["VI_vn"], .vi), (["en-VN", "vi-VN"], .en), (["fr-FR", "vi-VN"], .en),
            (["vie"], .en), ([], .en),
        ] { XCTAssertEqual(Language(preferred: preferred), expected, "\(preferred)") }
        XCTAssertEqual(Language.resolve(preferences: Preferences(), preferred: ["vi-VN"]), .vi)
        XCTAssertEqual(Language.resolve(preferences: Preferences(language: .en), preferred: ["vi-VN"]), .en)
        XCTAssertEqual(Language.resolve(override: "vi", preferences: { XCTFail("read"); return Preferences(language: .en) }(), preferred: []), .vi)
        XCTAssertEqual(Language.resolve(override: "xx", preferences: Preferences(language: .vi), preferred: ["en"]), .vi)
    }

    func testDamagedPreferencesMeanNoChoice() throws {
        let folder = try TemporaryFolder()
        let url = folder.url.appendingPathComponent("preferences.json")
        let store = PreferencesStore(directory: folder.url)
        XCTAssertEqual(store.load(), Preferences())
        for text in ["", "{", "[]", "5", "null", "{}", #"{"language":"xx"}"#, #"{"language":5}"#, #"{"language":null}"#, #"{"language":["en"]}"#, "\u{0}\u{1}"] {
            try Data(text.utf8).write(to: url)
            XCTAssertEqual(store.load(), Preferences(), text)
            try store.update { $0.language = .en } // and it can be replaced
            XCTAssertEqual(store.load().language, .en, text)
        }
        try Data(#"{"language":"vi","later":{"a":1}}"#.utf8).write(to: url)
        XCTAssertEqual(store.load().language, .vi)
        try store.update { $0.language = .en }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary)
        XCTAssertEqual(object, ["language": "en", "later": ["a": 1]], "what a later version stored is kept")
        try store.update { $0.language = nil }
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary)["language"])
    }

    /// The way from the click to the file, the menus and the next launch.
    func testTheChoiceOfThePageIsSavedAndPassedOn() throws {
        let folder = try TemporaryFolder()
        let store = PreferencesStore(directory: folder.url.appendingPathComponent("new"))
        final class Seen: @unchecked Sendable { var languages: [Language] = []; var reply: BridgeService.Reply? }
        let seen = Seen()
        let setting = LanguageSetting(.vi, store: store) { seen.languages.append($0) }
        func service(_ access: BridgeService.Access) -> BridgeService {
            BridgeService(
                controller: Controller(
                    openTransport: { XCTFail("not the keyboard's business"); throw Hi75Error.deviceNotFound },
                    listDevices: { XCTFail("nor this"); return [] }, supportDirectory: folder.url),
                access: access, wireless: nil, language: setting, setup: SetupSetting(SetupProgress(), store: nil), openSettings: {}, reopen: {})
        }
        func send(_ params: [String: Any], frame: Bool = true, to service: BridgeService) -> BridgeService.Reply? {
            seen.reply = nil
            service.submit(["method": "setLanguage", "params": params], from: BridgeSender(isMainFrame: frame, scheme: "hi75", host: "app", port: 0)) {
                seen.reply = $0
            }
            return seen.reply
        }
        for bad in [[:], ["language": "xx"], ["language": 1], ["language": "en", "more": 1], ["value": "en"]] as [[String: Any]] {
            guard case .failure(let failure) = send(bad, to: service(.full)) else { XCTFail("\(bad)"); continue }
            XCTAssertEqual(failure.code, "invalid_params")
        }
        guard case .failure(.untrustedSender) = send(["language": "en"], frame: false, to: service(.full)) else { return XCTFail("a frame may not") }
        XCTAssertEqual(setting.current, .vi)
        XCTAssertEqual(seen.languages, [])
        XCTAssertEqual(store.load(), Preferences())

        XCTAssertEqual(send(["language": "en"], to: service(.full)), .success(#"{"language":"en"}"#))
        XCTAssertEqual(setting.current, .en)
        XCTAssertEqual(seen.languages, [.en])
        XCTAssertEqual(store.load().language, .en)
        // The next launch, on a Mac in Vietnamese, and `hi75ctl`.
        XCTAssertEqual(Language.resolve(preferences: store.load(), preferred: ["vi-VN"]), .en)
        XCTAssertEqual(AppOrigin.start(in: .en, setup: SetupProgress(isComplete: true)).absoluteString, "hi75://app/index.html?lang=en")

        // One that cannot be saved is reported, and still takes effect.
        let blocked = folder.url.appendingPathComponent("file")
        try Data().write(to: blocked)
        let unsaved = LanguageSetting(.en, store: PreferencesStore(directory: blocked)) { _ in }
        XCTAssertThrowsError(try unsaved.choose(.vi)) { XCTAssertEqual(($0 as? Hi75Error)?.code, "file_error") }
        XCTAssertEqual(unsaved.current, .vi)
    }

    // MARK: Backups

    /// The sentences on users' disks. A changed wording must go on recognizing them, see `BackupReason`.
    func testStoredReasonsAreRecognized() throws {
        let stored: [(sentence: String, reason: BackupReason, code: String)] = [
            ("Sao lưu thủ công", .manual, "manual"),
            ("Trước khi chỉnh đèn", .beforeLighting, "before_lighting"),
            ("Trước khi đổi hẹn giờ ngủ", .beforeSleepTimer, "before_sleep_timer"),
            ("Trước khi đổi chế độ núm", .beforeKnobMode, "before_knob_mode"),
            ("Trước khi tự kiểm tra ghi", .beforeSelfTest, "before_self_test"),
            ("Trước khi khôi phục", .beforeRestore, "before_restore"),
            ("Tự kiểm tra ghi: trạng thái thử, không cần khôi phục", .selfTestState, "self_test_state"),
            ("Trước khi đổi bảng màu", .beforePalette, "before_palette"),
            ("Trước khi khôi phục bảng màu", .beforePaletteRestore, "before_palette_restore"),
        ]
        XCTAssertEqual(stored.map(\.reason), BackupReason.allCases)
        func shown(reason: String?, code: String?) throws -> LocalizedText {
            var meta: [String: Any] = ["modelID": "0xA3", "timestamp": "2026-12-25T00:00:00Z", "toolVersion": "0.7.0", "files": [:] as [String: Any]]
            meta["reason"] = reason
            meta["reasonCode"] = code
            return try JSONDecoder().decode(BackupMeta.self, from: JSONSerialization.data(withJSONObject: meta)).reasonText
        }
        for (sentence, reason, code) in stored {
            XCTAssertEqual(reason.rawValue, code)
            XCTAssertEqual(try shown(reason: sentence, code: nil), reason.text)
            XCTAssertEqual(try shown(reason: nil, code: code), reason.text)
            XCTAssertFalse(hasVietnamese(reason.text.en))
            XCTAssertEqual(reason.text.vi, sentence)
        }
        XCTAssertEqual(try shown(reason: nil, code: nil), BackupReason.manual.text)
        for own in ["trước khi chỉnh đèn", "Trước khi chỉnh đèn ", "Của tôi", ""] {
            XCTAssertEqual(try shown(reason: own, code: nil), LocalizedText(verbatim: own), "shown as stored")
            XCTAssertEqual(try shown(reason: own, code: "from_a_later_version"), LocalizedText(verbatim: own))
        }
    }

    // MARK: The bundle

    func testTheBundleNamesEveryLanguage() throws {
        let script = try String(contentsOf: package.appendingPathComponent("Scripts/make-app.sh"), encoding: .utf8)
        let list = try XCTUnwrap(matches(#"<key>CFBundleLocalizations</key><array>(.*)</array>"#, in: script).first)
        XCTAssertEqual(try matches(#"<string>(\w+)</string>"#, in: list), Language.allCases.map(\.rawValue))
    }
}

/// One `LocalizedText(vi: …, en: …)` as it is written in a table.
private struct TableEntry {
    struct Literal {
        /// Without quotes; every value is a `#`.
        var text = ""
        var values: [String] = []

        var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        /// `\(x.vi)` in one language is `\(x.en)` in the other.
        func values(of language: String) -> [String] {
            values.map { $0.hasSuffix(language) ? String($0.dropLast(language.count)) + ".*" : $0 }.sorted()
        }
        var outerSpace: [String] {
            let start = text.range(of: #"^(\\n|\s)*"#, options: .regularExpression).map { String(text[$0]) } ?? ""
            let end = text.range(of: #"(\\n|\s)*$"#, options: .regularExpression).map { String(text[$0]) } ?? ""
            return [start, end]
        }
    }

    let vi: Literal
    let en: Literal

    static func all(in source: String) -> [TableEntry] {
        source.components(separatedBy: "LocalizedText(").dropFirst().compactMap { part in
            var rest = part[...]
            guard let vi = literal(after: "vi:", in: &rest), skip(",", in: &rest), let en = literal(after: "en:", in: &rest), skip(")", in: &rest)
            else { return nil }
            return TableEntry(vi: vi, en: en)
        }
    }

    private static func skip(_ token: String, in rest: inout Substring) -> Bool {
        rest = rest.drop(while: \.isWhitespace)
        guard rest.hasPrefix(token) else { return false }
        rest = rest.dropFirst(token.count)
        return true
    }

    private static func literal(after label: String, in rest: inout Substring) -> Literal? {
        guard skip(label, in: &rest) else { return nil }
        rest = rest.drop(while: \.isWhitespace)
        let quote = rest.hasPrefix("\"\"\"") ? "\"\"\"" : "\""
        guard skip(quote, in: &rest) else { return nil }
        var literal = Literal()
        while !rest.isEmpty, !rest.hasPrefix(quote) {
            if rest.hasPrefix("\\(") {
                var depth = 0
                let value = rest.dropFirst().prefix { character in
                    if character == "(" { depth += 1 }
                    if character == ")" { depth -= 1 }
                    return depth > 0
                }
                literal.values.append(String(value.dropFirst()))
                literal.text += "#"
                rest = rest.dropFirst(value.count + 2)
            } else {
                let length = rest.hasPrefix("\\") ? 2 : 1
                literal.text += rest.prefix(length)
                rest = rest.dropFirst(length)
            }
        }
        rest = rest.dropFirst(quote.count)
        return literal
    }
}
