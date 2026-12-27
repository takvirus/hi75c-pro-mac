/// Every text of the command line, and every message of Hi75Core that can reach the page.
/// The app's own texts are in `Hi75AppSupport/AppStrings.swift`, the pages' in their `strings.js`.
///
/// To add one: a member here with both languages, each as one literal; then use it as `Strings.name`.
/// A text with values in it is a function. A value that is itself a text is a `LocalizedText`, and
/// is put in as `\(value.vi)` and `\(value.en)`.
///
/// `LocalizationTests` reads this file. It goes red when the two languages do not take the same
/// values, when one is empty, or when Vietnamese is found in the English one or in another file.
public enum Strings {
    // MARK: Errors (`Hi75Error`)

    static let plugInCable = LocalizedText(
        vi: "Cắm dây USB-C và gạt công tắc sang chế độ dây.",
        en: "Connect the USB-C cable and set the switch to wired mode.")
    static let deviceNotFound = LocalizedText(
        vi: "Không tìm thấy bàn phím Hi75C Pro qua dây USB. \(plugInCable.vi)",
        en: "No Hi75C Pro was found over USB. \(plugInCable.en)")
    static func wrongModel(_ id: String) -> LocalizedText {
        LocalizedText(
            vi: "Thiết bị này không phải Hi75C Pro (mã model \(id), cần 0xA3). Dừng lại, không đọc gì thêm.",
            en: "This device is not a Hi75C Pro (model ID \(id), expected 0xA3). Stopped without reading anything else.")
    }
    static let accessDenied = LocalizedText(
        vi: "macOS từ chối quyền mở thiết bị USB. Dừng lại.",
        en: "macOS denied access to the USB device. Stopped.")
    static let busy = LocalizedText(
        vi: "Một cửa sổ Hi75C hoặc một lệnh hi75ctl khác đang dùng bàn phím. Đợi một chút rồi thử lại.",
        en: "Another Hi75C window or hi75ctl command is using the keyboard. Wait a moment, then try again.")
    static func usbError(during operation: LocalizedText, code: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Lỗi USB khi \(operation.vi): \(code.vi).",
            en: "USB error while \(operation.en): \(code.en).")
    }
    static func badReply(command: String, reason: LocalizedText, head: String) -> LocalizedText {
        LocalizedText(
            vi: "Phản hồi không hợp lệ cho lệnh \(command): \(reason.vi). 16 byte đầu: \(head)",
            en: "Invalid reply to command \(command): \(reason.en). First 16 bytes: \(head)")
    }
    static func badTrailer(_ tail: String) -> LocalizedText {
        LocalizedText(
            vi: "Khối cấu hình không kết thúc bằng 5A A5 (nhận được \(tail)), nên không dùng dữ liệu này.",
            en: "The configuration block does not end in 5A A5 (got \(tail)), so this data was not used.")
    }
    static func fileError(_ detail: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "Lỗi ghi tệp: \(detail.vi)", en: "File error: \(detail.en)")
    }
    static let inputClosed = LocalizedText(
        vi: "Đầu vào đã đóng trước khi làm xong các bước.",
        en: "The input was closed before all steps were done.")
    static func usage(_ detail: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "\(detail.vi) Xem hướng dẫn: hi75ctl --help",
            en: "\(detail.en) For help, run: hi75ctl --help")
    }
    static let notCalibrated = LocalizedText(
        vi: "Chưa hiệu chỉnh bàn phím nên chưa thể chỉnh đèn. Hãy đo bàn phím trong ứng dụng Hi75C trước.",
        en: "Lighting can’t be changed until the keyboard is calibrated. Calibrate it in the Hi75C app first.")
    static func outOfRange(_ field: LocalizedText, value: Int, from low: Int, to high: Int) -> LocalizedText {
        LocalizedText(
            vi: "Giá trị \(field.vi) \(value) không hợp lệ, cần từ \(low) đến \(high).",
            en: "\(value) is not a valid \(field.en). Use \(low) to \(high).")
    }
    static func outOfRange(_ field: LocalizedText, value: Int, allowed: String) -> LocalizedText {
        LocalizedText(
            vi: "Giá trị \(field.vi) \(value) không hợp lệ, chỉ nhận \(allowed).",
            en: "\(value) is not a valid \(field.en). Use one of these: \(allowed).")
    }
    static func calibrationInconclusive(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Kết quả đo chưa dùng được: \(reason.vi) Chưa lưu gì, hãy đo lại từ bước 1.",
            en: "The measurements can’t be used: \(reason.en) Nothing was saved. Calibrate again from step 1.")
    }
    static func effectNotAdjustable(_ effect: Int, adjustable: String) -> LocalizedText {
        LocalizedText(
            vi: "Hiệu ứng \(effect) không chỉnh được, chỉ chỉnh được hiệu ứng \(adjustable). Hãy chọn một hiệu ứng khác.",
            en: "Effect \(effect) can’t be adjusted. Only effects \(adjustable) can. Choose another effect.")
    }
    static func selfTestNotApplicable(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Không chạy được bài tự kiểm tra ghi: \(reason.vi).",
            en: "The write self-test can’t run: \(reason.en).")
    }
    static func selfTestFailed(_ detail: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Bài tự kiểm tra ghi KHÔNG đạt. \(detail.vi)",
            en: "The write self-test FAILED. \(detail.en)")
    }
    static func editOutOfBounds(_ offsets: String) -> LocalizedText {
        LocalizedText(
            vi: "Đã chặn một thay đổi ngoài phạm vi cho phép (cfg \(offsets)). Chưa ghi gì vào bàn phím.",
            en: "Blocked a change outside the allowed range (cfg \(offsets)). Nothing was written to the keyboard.")
    }
    static func paletteInvalid(_ problem: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Bảng màu không trọn vẹn (\(problem.vi)) nên không ghi vào bàn phím.",
            en: "The palette is incomplete (\(problem.en)), so it was not written to the keyboard.")
    }
    static func paletteEditOutOfBounds(_ offsets: String) -> LocalizedText {
        LocalizedText(
            vi: "Đã chặn một thay đổi ngoài phạm vi cho phép (bảng màu \(offsets)). Chưa ghi gì vào bàn phím.",
            en: "Blocked a change outside the allowed range (palette \(offsets)). Nothing was written to the keyboard.")
    }
    static func colourNotSelected(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Màu mới đã nằm trong bàn phím, nhưng hiệu ứng chưa chuyển sang dùng màu đó. \(reason.vi)",
            en: "The new color is stored in the keyboard, but the effect has not switched to it. \(reason.en)")
    }
    static func backupNotFound(_ id: String) -> LocalizedText {
        LocalizedText(vi: "Không tìm thấy bản sao lưu \"\(id)\".", en: "Backup \"\(id)\" was not found.")
    }
    static func backupInvalid(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Không dùng được bản sao lưu này: \(reason.vi). Chưa ghi gì vào bàn phím.",
            en: "This backup can’t be used: \(reason.en). Nothing was written to the keyboard.")
    }
    static func unknownMethod(_ name: String) -> LocalizedText {
        LocalizedText(vi: "Không có phương thức \"\(name)\".", en: "There is no method \"\(name)\".")
    }
    static func invalidParams(_ detail: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "Tham số không hợp lệ: \(detail.vi).", en: "Invalid parameters: \(detail.en).")
    }

    // MARK: After a write that could not be confirmed (`WriteFailure`)

    static let writeFailed = LocalizedText(
        vi: "Ghi vào bàn phím không thành công.",
        en: "Writing to the keyboard failed.")
    static func bytesDiffer(_ count: Int, _ list: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Có \(count) byte không khớp: \(list.vi).",
            en: "Bytes that don’t match: \(count) (\(list.en)).")
    }
    static func byteDiffers(_ name: String, wanted: String, found: String) -> LocalizedText {
        LocalizedText(
            vi: "\(name) cần \(wanted), đọc lại được \(found)",
            en: "\(name) should be \(wanted), read back \(found)")
    }
    static func configPutBack(backup: String) -> LocalizedText {
        LocalizedText(
            vi: "Đã trả bàn phím về cấu hình ngay trước lần ghi này (bản sao lưu \(backup)).",
            en: "The keyboard is back to the configuration it had just before this write (backup \(backup)).")
    }
    static func configNotPutBack(backup: String) -> LocalizedText {
        LocalizedText(
            vi: "KHÔNG xác nhận được bàn phím đã về cấu hình ngay trước lần ghi này. Hãy rút dây, cắm lại rồi khôi phục bản sao lưu giữ cấu hình đó: \(backup).",
            en: "COULD NOT confirm that the keyboard is back to the configuration it had just before this write. Unplug the cable, plug it back in, then restore the backup that holds that configuration: \(backup).")
    }
    static func palettePutBack(backup: String) -> LocalizedText {
        LocalizedText(
            vi: "Đã trả bảng màu về như ngay trước lần ghi này (bản sao lưu \(backup)).",
            en: "The palette is back to what it was just before this write (backup \(backup)).")
    }
    static func paletteNotPutBack(backup: String) -> LocalizedText {
        LocalizedText(
            vi: "KHÔNG xác nhận được bảng màu đã về như ngay trước lần ghi này. Hãy rút dây, cắm lại rồi trả mọi màu về màu gốc ở mục Sao lưu và khôi phục của thẻ Bàn phím trong ứng dụng, hoặc chạy: hi75ctl palette-restore \(backup)",
            en: "COULD NOT confirm that the palette is back to what it was just before this write. Unplug the cable, plug it back in, then restore the original colors in the Backups and restore section of the Keyboard tab of the app, or run: hi75ctl palette-restore \(backup)")
    }

    // MARK: What was being done over USB. Continues "USB error while …".

    public static let sendingReadRequest = LocalizedText(vi: "gửi yêu cầu đọc", en: "sending a read request")
    public static let writingConfig = LocalizedText(vi: "ghi cấu hình", en: "writing the configuration")
    public static let writingPalette = LocalizedText(vi: "ghi bảng màu", en: "writing the palette")
    public static let openingKeyboard = LocalizedText(vi: "mở bàn phím", en: "opening the keyboard")
    public static let receivingReply = LocalizedText(vi: "nhận phản hồi", en: "receiving the reply")
    public static let startingUSB = LocalizedText(vi: "khởi tạo USB", en: "starting USB")
    public static let listingDevices = LocalizedText(vi: "liệt kê thiết bị", en: "listing devices")
    public static let readingDescriptor = LocalizedText(
        vi: "đọc mô tả thiết bị", en: "reading a device description")
    public static func sentOnly(_ sent: Int, of total: Int) -> LocalizedText {
        LocalizedText(vi: "chỉ gửi được \(sent)/\(total) byte", en: "only \(sent) of \(total) bytes were sent")
    }

    // MARK: What was wrong with a reply. Goes into `badReply`.

    static let emptyReply = LocalizedText(vi: "gói trả lời rỗng", en: "the reply is empty")
    static let wrongReportID = LocalizedText(vi: "sai report id", en: "the report ID is wrong")
    static func shortReply(_ count: Int, needed: Int) -> LocalizedText {
        LocalizedText(
            vi: "gói quá ngắn (\(count) byte, cần ít nhất \(needed))",
            en: "the reply is too short (\(count) bytes, at least \(needed) needed)")
    }
    static let replyToAnother = LocalizedText(
        vi: "bàn phím trả lời cho một lệnh khác", en: "the keyboard answered a different command")
    static func configLength(_ count: Int) -> LocalizedText {
        LocalizedText(vi: "khối cấu hình dài \(count) byte", en: "the configuration block is \(count) bytes long")
    }

    // MARK: Files

    static func readBackDiffers(_ name: String) -> LocalizedText {
        LocalizedText(
            vi: "\(name) đọc lại không khớp dữ liệu gốc", en: "\(name) does not match the original data when read back")
    }
    static func originalPaletteDamaged(_ path: String) -> LocalizedText {
        LocalizedText(
            vi: "\(path) bị hỏng nên chưa ghi bảng màu. Hãy chuyển tệp này đi nơi khác rồi thử lại",
            en: "\(path) is damaged, so the palette was not written. Move this file somewhere else, then try again")
    }
    static let diskFull = LocalizedText(vi: "ổ đĩa đã đầy", en: "the disk is full")
    static let fileNotAllowed = LocalizedText(vi: "không có quyền truy cập", en: "permission denied")
    static let volumeReadOnly = LocalizedText(vi: "ổ đĩa chỉ cho đọc", en: "the disk is read-only")
    static let fileExists = LocalizedText(vi: "tệp đã có sẵn", en: "the file already exists")
    static let fileMissing = LocalizedText(vi: "không tìm thấy tệp", en: "the file was not found")
    static func systemError(domain: String, code: Int) -> LocalizedText {
        LocalizedText(vi: "lỗi hệ thống \(domain) \(code)", en: "system error \(domain) \(code)")
    }

    // MARK: Backups

    /// What a backup was made for. Backups made before 0.8.0 hold the Vietnamese sentence itself and
    /// are recognized by it, so a changed one needs its old wording kept in `BackupReason.init(stored:)`.
    static func backupReason(_ reason: BackupReason) -> LocalizedText {
        switch reason {
        case .manual: return LocalizedText(vi: "Sao lưu thủ công", en: "Manual backup")
        case .beforeLighting: return LocalizedText(vi: "Trước khi chỉnh đèn", en: "Before changing the lighting")
        case .beforeSleepTimer:
            return LocalizedText(vi: "Trước khi đổi hẹn giờ ngủ", en: "Before changing the sleep timer")
        case .beforeKnobMode: return LocalizedText(vi: "Trước khi đổi chế độ núm", en: "Before changing the knob mode")
        case .beforeSelfTest: return LocalizedText(vi: "Trước khi tự kiểm tra ghi", en: "Before the write self-test")
        case .beforeRestore: return LocalizedText(vi: "Trước khi khôi phục", en: "Before restoring a backup")
        case .selfTestState:
            return LocalizedText(
                vi: "Tự kiểm tra ghi: trạng thái thử, không cần khôi phục",
                en: "Write self-test: a test state, no need to restore it")
        case .beforePalette: return LocalizedText(vi: "Trước khi đổi bảng màu", en: "Before changing the palette")
        case .beforePaletteRestore:
            return LocalizedText(vi: "Trước khi khôi phục bảng màu", en: "Before restoring the palette")
        }
    }
    static func notAFolder(_ path: String) -> LocalizedText {
        LocalizedText(vi: "\"\(path)\" không phải là thư mục.", en: "\"\(path)\" is not a folder.")
    }
    static func folderOutsideHome(_ path: String) -> LocalizedText {
        LocalizedText(
            vi: "Thư mục \"\(path)\" chưa có và nằm ngoài thư mục nhà nên không tự tạo.",
            en: "The folder \"\(path)\" does not exist and is outside your home folder, so it was not created.")
    }
    static func backupOfOtherModel(_ model: String) -> LocalizedText {
        LocalizedText(
            vi: "bản này của model \(model), không phải Hi75C Pro", en: "it is from model \(model), not a Hi75C Pro")
    }
    static func checksumDiffers(_ file: String) -> LocalizedText {
        LocalizedText(
            vi: "\(file) không khớp mã sha256 đã ghi", en: "\(file) does not match its recorded SHA-256 checksum")
    }
    static let backupBadTrailer = LocalizedText(
        vi: "khối cấu hình không kết thúc bằng 5A A5", en: "the configuration block does not end in 5A A5")
    static let backupWithoutPalette = LocalizedText(vi: "bản này không có bảng màu", en: "it has no palette")
    static func backupBadName(_ id: String) -> LocalizedText {
        LocalizedText(vi: "tên \"\(id)\" không hợp lệ", en: "the name \"\(id)\" is not valid")
    }
    static let backupDamaged = LocalizedText(
        vi: "thiếu tệp hoặc tệp bị hỏng", en: "a file is missing or damaged")
    static func palette(_ problem: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "bảng màu \(problem.vi)", en: "in the palette, \(problem.en)")
    }

    // MARK: What was wrong with a palette

    static func paletteLength(_ count: Int, needed: Int) -> LocalizedText {
        LocalizedText(vi: "dài \(count) byte, cần \(needed)", en: "the length is \(count) bytes instead of \(needed)")
    }
    static func paletteMark(at offset: Int, found: String, wanted: String) -> LocalizedText {
        LocalizedText(
            vi: "byte \(offset) trở đi là \(found), cần \(wanted)",
            en: "the bytes from \(offset) on are \(found) instead of \(wanted)")
    }
    static func paletteBlackRow(_ row: Int) -> LocalizedText {
        LocalizedText(vi: "hàng \(row) toàn số 0", en: "row \(row) is all zeros")
    }
    static let colourNeedsThreeBytes = LocalizedText(
        vi: "Màu cần đúng 3 byte RGB.", en: "A color needs exactly 3 RGB bytes.")

    // MARK: Names of values. Go into `outOfRange`.

    static let effectField = LocalizedText(vi: "hiệu ứng", en: "effect")
    static let brightnessField = LocalizedText(vi: "độ sáng", en: "brightness")
    static let speedField = LocalizedText(vi: "tốc độ", en: "speed")
    static let colourField = LocalizedText(vi: "màu", en: "color")
    static let sleepTimerField = LocalizedText(vi: "hẹn giờ ngủ", en: "sleep timer")
    static let knobModeField = LocalizedText(vi: "chế độ núm", en: "knob mode")
    static let colourSlotField = LocalizedText(vi: "ô màu", en: "color slot")
    static let effectWithColoursField = LocalizedText(
        vi: "hiệu ứng có màu riêng", en: "effect with colors of its own")

    // MARK: Calibration

    static let noByteChanged = LocalizedText(vi: "Không thấy byte nào thay đổi.", en: "No byte changed.")
    static func bytesChanged(_ count: Int) -> LocalizedText {
        LocalizedText(
            vi: "Có \(count) byte cùng thay đổi, cần đúng 1.",
            en: "\(count) bytes changed at once, where exactly 1 was expected.")
    }
    static func effectOutsideSlots(_ effect: Int) -> LocalizedText {
        LocalizedText(
            vi: "Hiệu ứng đang chạy (\(effect)) không nằm trong khoảng 1–18.",
            en: "The current effect (\(effect)) is not in the range 1–18.")
    }
    static func offsetFitsNoSlot(_ offset: Int, effect: Int) -> LocalizedText {
        LocalizedText(
            vi: "cfg[\(offset)] không khớp vị trí ô nào của hiệu ứng \(effect).",
            en: "cfg[\(offset)] does not match any slot position of effect \(effect).")
    }
    static func notOneStep(_ change: String) -> LocalizedText {
        LocalizedText(
            vi: "\(change): giá trị không thay đổi đúng 1 nấc.", en: "\(change): the value did not change by exactly 1 step.")
    }
    static let notBrightness = LocalizedText(
        vi: "Thay đổi này không phải độ sáng.", en: "This change is not a brightness change.")
    static func effectChangedBetweenSteps(from before: UInt8, to after: UInt8) -> LocalizedText {
        LocalizedText(
            vi: "Hiệu ứng đèn đã đổi từ \(before) sang \(after) giữa hai bước đo.",
            en: "The lighting effect changed from \(before) to \(after) between two calibration steps.")
    }
    static func maximumOutOfRange(_ maximum: Int, from low: Int, to high: Int) -> LocalizedText {
        LocalizedText(
            vi: "Mức sáng nhất đọc được là \(maximum), cần từ \(low) đến \(high).",
            en: "The brightest level read was \(maximum); it should be from \(low) to \(high).")
    }
    static func maximumBelowSeen(_ maximum: Int, seen: Int) -> LocalizedText {
        LocalizedText(
            vi: "Mức sáng nhất đọc được là \(maximum), trong khi trước đó đã có mức \(seen).",
            en: "The brightest level read was \(maximum), but level \(seen) had been seen before.")
    }
    static func speedStep(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "Bước tốc độ: \(reason.vi)", en: "Speed step: \(reason.en)")
    }
    static let speedStepPointsElsewhere = LocalizedText(
        vi: "Bước tốc độ chỉ vào vị trí ô khác với bước độ sáng.",
        en: "The speed step points to a different slot position than the brightness step.")
    static func foundBrightness(_ change: String) -> LocalizedText {
        LocalizedText(vi: "Đã xác định vị trí độ sáng: \(change).", en: "Found where brightness is stored: \(change).")
    }
    static func fasterIsHigher(_ change: String) -> LocalizedText {
        LocalizedText(
            vi: "Đã xác định chiều tốc độ: số lớn hơn là nhanh hơn (\(change)).",
            en: "Found the speed direction: a higher number is faster (\(change)).")
    }
    static func fasterIsLower(_ change: String) -> LocalizedText {
        LocalizedText(
            vi: "Đã xác định chiều tốc độ: số nhỏ hơn là nhanh hơn (\(change)).",
            en: "Found the speed direction: a lower number is faster (\(change)).")
    }
    static func noConclusion(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Chưa kết luận được. \(reason.vi) Hãy thử lại, chỉ bấm phím tắt đúng một lần.",
            en: "No conclusion yet. \(reason.en) Try again, and press the shortcut exactly once.")
    }

    // MARK: Parameters of the methods for the page. Go into `invalidParams`.

    static let needsObject = LocalizedText(vi: "cần một đối tượng JSON", en: "a JSON object is needed")
    static func unknownKeys(_ keys: String) -> LocalizedText {
        LocalizedText(vi: "không nhận khóa \(keys)", en: "unknown keys: \(keys)")
    }
    static let missingKeyOrWrongType = LocalizedText(
        vi: "thiếu khóa hoặc sai kiểu dữ liệu", en: "a key is missing or has the wrong type")
    static func needsHexDigits(_ name: String, _ count: Int) -> LocalizedText {
        LocalizedText(
            vi: "\(name) phải gồm đúng \(count) chữ số hex", en: "\(name) must be exactly \(count) hex digits")
    }
    static let speedPairNeeded = LocalizedText(
        vi: "speedBefore và speedAfter phải đi cùng nhau", en: "speedBefore and speedAfter must be given together")

    // MARK: Command line: wrong usage

    static func missingValue(_ option: String) -> LocalizedText {
        LocalizedText(vi: "Thiếu giá trị cho \(option).", en: "Missing value for \(option).")
    }
    static func badValue(_ text: String, of option: String) -> LocalizedText {
        LocalizedText(
            vi: "Giá trị \"\(text)\" của \(option) không hợp lệ.", en: "\"\(text)\" is not a valid value for \(option).")
    }
    static func badRGB(_ text: String) -> LocalizedText {
        LocalizedText(
            vi: "Giá trị \"\(text)\" của --rgb không hợp lệ, cần dạng RRGGBB.",
            en: "\"\(text)\" is not a valid value for --rgb. Use the form RRGGBB.")
    }
    static func notAccepted(_ argument: String, by command: String) -> LocalizedText {
        LocalizedText(
            vi: "Lệnh \(command) không nhận \"\(argument)\".", en: "The \(command) command does not take \"\(argument)\".")
    }
    static func repeated(_ option: String) -> LocalizedText {
        LocalizedText(vi: "\(option) bị lặp lại.", en: "\(option) is given more than once.")
    }
    static let setNeedsOption = LocalizedText(
        vi: "Lệnh set cần ít nhất một tùy chọn.", en: "The set command needs at least one option.")
    static let keyboardSetNeedsOne = LocalizedText(
        vi: "Lệnh keyboard-set cần đúng một trong --sleep hoặc --knob.",
        en: "The keyboard-set command needs exactly one of --sleep and --knob.")
    static let paletteSetNeedsAll = LocalizedText(
        vi: "Lệnh palette-set cần đủ --effect, --slot và --rgb.",
        en: "The palette-set command needs --effect, --slot, and --rgb.")
    static func needsBackupName(_ command: String) -> LocalizedText {
        LocalizedText(
            vi: "Lệnh \(command) cần đúng một tên bản sao lưu.", en: "The \(command) command needs exactly one backup name.")
    }
    static let apiNeedsMethod = LocalizedText(
        vi: "Lệnh api cần tên phương thức và JSON (nếu có).",
        en: "The api command needs a method name and, optionally, JSON.")
    static func unknownCommand(_ name: String) -> LocalizedText {
        LocalizedText(vi: "Không có lệnh \"\(name)\".", en: "There is no command \"\(name)\".")
    }

    // MARK: Command line: help

    static func help(version: String, effects: String, off: Int, adjustable: String, original: String, automaticLimit: Int) -> LocalizedText {
        LocalizedText(
            vi: """
                hi75ctl \(version) — đọc và chỉnh cấu hình bàn phím LEOBOG Hi75C Pro qua dây USB.
                Trước mỗi lần ghi, công cụ tự sao lưu; ghi xong thì đọc lại để kiểm tra.
                Luôn giữ bản gốc và các bản sao lưu thủ công; trong các bản tự động chỉ giữ \(automaticLimit) bản mới nhất.

                Cách dùng: hi75ctl <lệnh> [tùy chọn]

                Chỉ đọc:
                  status    Xem bàn phím hoặc đầu thu 2.4G có đang cắm vào máy không.
                  probe     Đọc model, cấu hình, bảng màu rồi lưu một bản sao lưu.
                              --no-backup           không lưu bản sao lưu
                              --backup-dir <thư mục> lưu vào thư mục khác (đã có sẵn, hoặc nằm trong thư mục nhà)
                  watch     Theo dõi và in ra từng byte cấu hình thay đổi. Nhấn Ctrl-C để dừng.
                              --interval-ms <số>    khoảng cách giữa hai lần đọc (mặc định 400)
                              --once-after <giây>   chờ chừng ấy giây, so sánh một lần rồi thoát
                  learn     Hướng dẫn bấm từng phím tắt và ghi lại byte nào thay đổi.
                  keyboard  Xem hẹn giờ ngủ, chế độ núm và mức chống dội phím.
                  palette   Xem bảng màu của từng hiệu ứng, đánh dấu hàng khác màu gốc của hãng.
                  backups   Liệt kê các bản sao lưu, mới nhất trước, có đánh dấu bản gốc.
                  --help    Hiện hướng dẫn này.

                Có ghi vào bàn phím:
                  set       Chỉnh đèn (cần đo bàn phím trong ứng dụng Hi75C trước). Không nêu mục nào thì giữ nguyên mục đó.
                              --effect <số>         \(effects); \(off) là tắt đèn
                              --brightness <số>  --speed <0-4>  --color <0-7>
                  keyboard-set    Đổi một cài đặt của bàn phím, mỗi lần một mục. Chưa kiểm chứng trên dòng máy này.
                              --sleep <0-40>        hẹn giờ ngủ, đơn vị 30 giây; 0 là không ngủ
                              --knob <0|1>          1 là núm chỉnh đèn, 0 là núm chỉnh âm lượng
                  palette-set     Đổi một ô trong bảng màu. Đã thử trên máy thật với hiệu ứng 1, ô 0; các ô khác chưa thử.
                              --effect <số>         \(adjustable)
                              --slot <0-6>  --rgb <RRGGBB>
                  palette-restore <tên>   Trả bảng màu về một bản sao lưu có bảng màu, hoặc về
                              \(original): bảng màu có trước lần ghi bảng màu đầu tiên.
                  restore <tên>   Khôi phục cấu hình từ một bản sao lưu.
                  selftest-write  Đổi thử một byte không dùng đến rồi trả lại như cũ, để kiểm tra việc ghi.

                Dành cho người phát triển:
                  api <phương thức> [JSON]   Gọi thẳng giao diện dành cho ứng dụng.

                Mã thoát: 0 thành công, 2 không thấy bàn phím, 3 sai model,
                          4 lỗi đọc/ghi hoặc giao thức, 64 sai cú pháp lệnh.
                Dữ liệu được lưu trong ~/Library/Application Support/Hi75C/
                Ngôn ngữ theo lựa chọn trong ứng dụng; đổi cho một lần chạy bằng HI75C_LANG=vi hoặc HI75C_LANG=en.
                """,
            en: """
                hi75ctl \(version) — reads and changes the configuration of a LEOBOG Hi75C Pro keyboard over USB.
                Before each write the tool makes a backup; after it, it reads the data back to check it.
                The original and manual backups are always kept; of the automatic ones, only the newest \(automaticLimit).

                Usage: hi75ctl <command> [options]

                Read only:
                  status    Show whether the keyboard or the 2.4 GHz receiver is plugged in.
                  probe     Read the model, configuration, and palette, then save a backup.
                              --no-backup           do not save a backup
                              --backup-dir <folder> save to another folder (an existing one, or one in your home folder)
                  watch     Print each configuration byte as it changes. Press Ctrl-C to stop.
                              --interval-ms <n>     time between two reads (400 by default)
                              --once-after <s>      wait this many seconds, compare once, then exit
                  learn     Guide you through the shortcuts and record which bytes change.
                  keyboard  Show the sleep timer, knob mode, and key debounce.
                  palette   Show the palette of each effect and mark rows that differ from the factory colors.
                  backups   List the backups, newest first, and mark the original.
                  --help    Show this help.

                Writes to the keyboard:
                  set       Change the lighting (calibrate the keyboard in the Hi75C app first). Options left out stay as they are.
                              --effect <n>          \(effects); \(off) turns the lighting off
                              --brightness <n>  --speed <0-4>  --color <0-7>
                  keyboard-set    Change one keyboard setting at a time. Not confirmed on this model.
                              --sleep <0-40>        sleep timer, in units of 30 seconds; 0 is never
                              --knob <0|1>          1 makes the knob control lighting, 0 volume
                  palette-set     Change one slot of the palette. Tried on a real keyboard with effect 1, slot 0; other slots are untested.
                              --effect <n>          \(adjustable)
                              --slot <0-6>  --rgb <RRGGBB>
                  palette-restore <name>  Restore the palette from a backup that has one, or from
                              \(original): the palette from before the first palette write.
                  restore <name>  Restore the configuration from a backup.
                  selftest-write  Change one unused byte and put it back, to check that writing works.

                For developers:
                  api <method> [JSON]        Call the app’s interface directly.

                Exit codes: 0 success, 2 keyboard not found, 3 wrong model,
                            4 read, write, or protocol error, 64 wrong command syntax.
                Data is stored in ~/Library/Application Support/Hi75C/
                The language follows the choice made in the app; for a single run, set HI75C_LANG=vi or HI75C_LANG=en.
                """)
    }

    // MARK: Command line: status, probe, watch

    static let present = LocalizedText(vi: "có", en: "found")
    static let absent = LocalizedText(vi: "không thấy", en: "not found")
    static func wiredKeyboard(_ state: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "Bàn phím cắm dây (258A:010C): \(state.vi)", en: "Wired keyboard (258A:010C): \(state.en)")
    }
    static func receiver(_ state: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "Đầu thu 2.4G (3554:FA09): \(state.vi)", en: "2.4 GHz receiver (3554:FA09): \(state.en)")
    }
    static func deviceCount(_ count: Int) -> LocalizedText {
        LocalizedText(vi: "Tổng số thiết bị USB macOS báo: \(count)", en: "USB devices reported by macOS: \(count)")
    }
    static let noBluetoothHere = LocalizedText(
        vi: "Công cụ này không nhìn thấy kết nối Bluetooth. Pin và trạng thái khi dùng Bluetooth thì xem trong ứng dụng Hi75C Pro.",
        en: "This tool can’t see Bluetooth connections. To see the battery and status over Bluetooth, use the Hi75C Pro app.")
    static func modelLine(_ id: String) -> LocalizedText {
        LocalizedText(vi: "Model: Hi75C Pro (\(id))", en: "Model: Hi75C Pro (\(id))")
    }
    static func configHeading(_ size: Int) -> LocalizedText {
        LocalizedText(vi: "\nCấu hình (\(size) byte):", en: "\nConfiguration (\(size) bytes):")
    }
    static let trailerCorrect = LocalizedText(vi: "Dấu kết thúc 5A A5: đúng", en: "End mark 5A A5: correct")
    static func trailerWrong(_ tail: String) -> LocalizedText {
        LocalizedText(vi: "Dấu kết thúc 5A A5: SAI (\(tail))", en: "End mark 5A A5: WRONG (\(tail))")
    }
    static let firstColoursHeading = LocalizedText(
        vi: "\nBảng màu, 7 màu đầu (R G B):", en: "\nPalette, first 7 colors (R G B):")
    static func backupSaved(_ path: String) -> LocalizedText {
        LocalizedText(vi: "\nĐã sao lưu vào: \(path)", en: "\nBackup saved to: \(path)")
    }
    static let noChange = LocalizedText(vi: "Không có thay đổi.", en: "No changes.")
    static let watching = LocalizedText(
        vi: "Đang theo dõi cấu hình. Nhấn Ctrl-C để dừng.", en: "Watching the configuration. Press Ctrl-C to stop.")
    static let stopped = LocalizedText(vi: "Đã dừng.", en: "Stopped.")

    // MARK: Command line: what the bytes may mean (`Annotator`)

    static let effectNumber = LocalizedText(vi: "số hiệu ứng", en: "effect number")
    static let maybeCustomFlag = LocalizedText(
        vi: "có thể là cờ chế độ tùy chỉnh", en: "possibly the custom mode flag")
    static let maybeSleepTimer = LocalizedText(vi: "có thể là hẹn giờ ngủ", en: "possibly the sleep timer")
    static let maybeDebounce = LocalizedText(vi: "có thể là chống dội phím", en: "possibly the key debounce")
    static let maybeKnobMode = LocalizedText(vi: "có thể là chế độ núm", en: "possibly the knob mode")
    static let osModeMeaning = LocalizedText(vi: "chế độ hệ điều hành", en: "operating system mode")
    static let endMark = LocalizedText(vi: "dấu kết thúc khối", en: "end mark of the block")
    static let hypothesisA = LocalizedText(vi: "giả thuyết A (58)", en: "hypothesis A (58)")
    static let hypothesisB = LocalizedText(vi: "giả thuyết B (64)", en: "hypothesis B (64)")
    static func brightnessOfEffect(_ hypothesis: LocalizedText, _ effect: Int) -> LocalizedText {
        LocalizedText(
            vi: "\(hypothesis.vi): độ sáng của hiệu ứng \(effect)", en: "\(hypothesis.en): brightness of effect \(effect)")
    }
    static func speedAndColourOfEffect(_ hypothesis: LocalizedText, _ effect: Int) -> LocalizedText {
        LocalizedText(
            vi: "\(hypothesis.vi): tốc độ/màu của hiệu ứng \(effect)",
            en: "\(hypothesis.en): speed/color of effect \(effect)")
    }
    static func effectNumberField(_ value: UInt8) -> LocalizedText {
        LocalizedText(vi: "cfg[10] số hiệu ứng: \(value)", en: "cfg[10] effect number: \(value)")
    }
    static func customFlagField(_ value: UInt8) -> LocalizedText {
        LocalizedText(
            vi: "cfg[9]  cờ chế độ tùy chỉnh (giả thuyết): \(value)", en: "cfg[9]  custom mode flag (hypothesis): \(value)")
    }
    static func sleepTimerField(_ value: UInt8) -> LocalizedText {
        LocalizedText(vi: "cfg[24] hẹn giờ ngủ (giả thuyết): \(value)", en: "cfg[24] sleep timer (hypothesis): \(value)")
    }
    static func knobModeField(_ value: UInt8) -> LocalizedText {
        LocalizedText(vi: "cfg[26] chế độ núm (giả thuyết): \(value)", en: "cfg[26] knob mode (hypothesis): \(value)")
    }
    static func debounceField(_ value: UInt8) -> LocalizedText {
        LocalizedText(vi: "cfg[3]  chống dội phím (giả thuyết): \(value)", en: "cfg[3]  key debounce (hypothesis): \(value)")
    }
    static func osModeField(_ value: UInt8) -> LocalizedText {
        LocalizedText(vi: "cfg[27] chế độ hệ điều hành: \(value)", en: "cfg[27] operating system mode: \(value)")
    }
    static func noSlot(_ hypothesis: LocalizedText, effect: UInt8) -> LocalizedText {
        LocalizedText(
            vi: "\(hypothesis.vi): không có ô riêng cho hiệu ứng số \(effect)",
            en: "\(hypothesis.en): no slot for effect \(effect)")
    }
    static func slotContents(
        _ hypothesis: LocalizedText, slot: Int, brightness: UInt8, next: Int, packed: String, speed: UInt8, colour: UInt8
    ) -> LocalizedText {
        LocalizedText(
            vi: "\(hypothesis.vi): cfg[\(slot)] độ sáng \(brightness); cfg[\(next)] = \(packed) → tốc độ \(speed), màu \(colour)",
            en: "\(hypothesis.en): cfg[\(slot)] brightness \(brightness); cfg[\(next)] = \(packed) → speed \(speed), color \(colour)")
    }

    // MARK: Command line: learn

    static let pressBrighter = LocalizedText(vi: "Bấm Fn + ↑ một lần", en: "Press Fn + ↑ once")
    static let pressDimmer = LocalizedText(vi: "Bấm Fn + ↓ một lần", en: "Press Fn + ↓ once")
    static let pressFaster = LocalizedText(vi: "Bấm Fn + → một lần", en: "Press Fn + → once")
    static let pressSlower = LocalizedText(vi: "Bấm Fn + ← một lần", en: "Press Fn + ← once")
    static let pressNextColour = LocalizedText(vi: "Bấm Fn + Tab một lần", en: "Press Fn + Tab once")
    static let pressNextEffect = LocalizedText(vi: "Bấm Fn + \\ một lần", en: "Press Fn + \\ once")
    static let pressNextEffectAgain = LocalizedText(vi: "Bấm Fn + \\ thêm một lần nữa", en: "Press Fn + \\ once more")
    static let pressKnobLight = LocalizedText(vi: "Bấm Fn + Backspace một lần", en: "Press Fn + Backspace once")
    static let pressWindows = LocalizedText(vi: "Bấm Fn + W", en: "Press Fn + W")
    static let pressMac = LocalizedText(vi: "Bấm Fn + E (về lại Mac)", en: "Press Fn + E (back to Mac)")
    static func learnIntroduction(_ count: Int) -> LocalizedText {
        LocalizedText(
            vi: "Làm lần lượt \(count) bước trên chính bàn phím Hi75C Pro.",
            en: "Do the \(count) steps in order on the Hi75C Pro itself.")
    }
    static let learnHowTo = LocalizedText(
        vi: "Bấm xong mỗi phím tắt thì nhấn Enter. Muốn bỏ qua bước nào thì gõ s rồi Enter.",
        en: "After each shortcut, press Enter. To skip a step, type s, then press Enter.")
    static func learnStep(_ number: Int, of count: Int, _ instruction: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "\n[\(number)/\(count)] \(instruction.vi)", en: "\n[\(number)/\(count)] \(instruction.en)")
    }
    static let skipped = LocalizedText(vi: "  Đã bỏ qua.", en: "  Skipped.")
    static let nothingChanged = LocalizedText(vi: "  Không thấy thay đổi nào.", en: "  No changes seen.")
    static let summaryHeading = LocalizedText(vi: "\nTóm tắt:", en: "\nSummary:")
    static func resultSaved(_ path: String) -> LocalizedText {
        LocalizedText(vi: "\nĐã lưu kết quả vào: \(path)", en: "\nResult saved to: \(path)")
    }

    // MARK: Command line: the conclusions of learn (`CalibrationSummary`)

    static let noChangeInSteps = LocalizedText(
        vi: "Không có thay đổi nào ở các bước độ sáng và tốc độ, nên chưa kết luận được vị trí ô.",
        en: "Nothing changed in the brightness and speed steps, so the slot position is still unknown.")
    static func stepsAgree(_ hypothesis: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Các bước độ sáng và tốc độ đều khớp \(hypothesis.vi).",
            en: "The brightness and speed steps all match \(hypothesis.en).")
    }
    static func brightnessSeen(_ values: String) -> LocalizedText {
        LocalizedText(vi: "Giá trị độ sáng đã thấy: \(values).", en: "Brightness values seen: \(values).")
    }
    static func speedChanges(_ part: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Tốc độ làm đổi \(part.vi) của byte tốc độ/màu.", en: "Speed changes \(part.en) of the speed/color byte.")
    }
    static let highHalf = LocalizedText(vi: "nửa cao (4 bit trên)", en: "the high half (upper 4 bits)")
    static let lowHalf = LocalizedText(vi: "nửa thấp (4 bit dưới)", en: "the low half (lower 4 bits)")
    static let bothHalves = LocalizedText(vi: "cả hai nửa", en: "both halves")
    static let speedStepsDisagree = LocalizedText(
        vi: "Các bước tốc độ đổi những nửa byte khác nhau, chưa kết luận được tốc độ nằm ở đâu.",
        en: "The speed steps changed different halves of the byte, so where speed is stored is still unknown.")
    static let evidenceUnclear = LocalizedText(
        vi: "Bằng chứng chưa rõ ràng, KHÔNG kết luận vị trí ô là 58 hay 64.",
        en: "The evidence is unclear. NO conclusion on whether the slots start at 58 or 64.")
    static func stepsWithoutChange(_ steps: String) -> LocalizedText {
        LocalizedText(vi: "Bước không thấy thay đổi: \(steps).", en: "Steps without a change: \(steps).")
    }
    static func stepsSkipped(_ steps: String) -> LocalizedText {
        LocalizedText(vi: "Bước đã bỏ qua: \(steps).", en: "Skipped steps: \(steps).")
    }
    static func stepsRecorded(_ count: Int, of total: Int) -> LocalizedText {
        LocalizedText(vi: "Mới ghi được \(count)/\(total) bước.", en: "Only \(count) of \(total) steps were recorded.")
    }
    static func stepEvidence(_ step: String, effect: UInt8, _ evidence: LocalizedText, changes: String) -> LocalizedText {
        LocalizedText(
            vi: "\(step) (hiệu ứng \(effect)): \(evidence.vi); \(changes).",
            en: "\(step) (effect \(effect)): \(evidence.en); \(changes).")
    }
    static let evidenceNone = LocalizedText(vi: "không có thay đổi", en: "no change")
    static func evidenceSupports(_ hypothesis: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "khớp \(hypothesis.vi)", en: "matches \(hypothesis.en)")
    }
    static let evidenceBoth = LocalizedText(vi: "khớp cả hai giả thuyết", en: "matches both hypotheses")
    static let evidenceNeither = LocalizedText(vi: "không khớp giả thuyết nào", en: "matches neither hypothesis")
    static let evidenceEffectChanged = LocalizedText(
        vi: "số hiệu ứng cũng đổi nên không dùng được", en: "the effect number changed too, so this can’t be used")
    static let evidenceNoSlot = LocalizedText(
        vi: "hiệu ứng này không có ô riêng", en: "this effect has no slot of its own")

    // MARK: Command line: palette

    static let paletteHeading = LocalizedText(
        vi: "Bảng màu: mỗi hàng 7 ô (0 đến 6), mỗi ô một màu RRGGBB.",
        en: "Palette: 7 slots per row (0 to 6), one RRGGBB color per slot.")
    static let paletteRows = LocalizedText(
        vi: "Hàng ứng với số hiệu ứng: đã thử đúng trên máy thật với hiệu ứng 1, ô 0; các hàng và ô khác suy ra theo cùng quy tắc.",
        en: "The row is the effect number. This was confirmed on a real keyboard with effect 1, slot 0; the other rows and slots are assumed to follow the same rule.")
    static let notFactoryColours = LocalizedText(
        vi: "  ← khác màu gốc của hãng", en: "  ← differs from the factory colors")
    static let notAnEffectWithColours = LocalizedText(
        vi: "  (không phải hiệu ứng có màu)", en: "  (not an effect with colors)")
    static func paletteTail(_ bytes: String) -> LocalizedText {
        LocalizedText(vi: "Phần đuôi, không bao giờ sửa: \(bytes)", en: "Tail, never changed: \(bytes)")
    }
    static func howToUseSlot(effect: Int, slot: Int, command: String) -> LocalizedText {
        LocalizedText(
            vi: "Để hiệu ứng \(effect) dùng ô \(slot): \(command)", en: "To make effect \(effect) use slot \(slot): \(command)")
    }
    static let paletteUnchanged = LocalizedText(
        vi: "Bảng màu trên bàn phím đã đúng như vậy, không ghi gì.",
        en: "The keyboard already has this palette. Nothing was written.")
    static func paletteWritten(_ count: Int) -> LocalizedText {
        LocalizedText(
            vi: "Đã ghi và đọc lại đúng, \(count) byte thay đổi:", en: "Written and read back correctly. Changed bytes: \(count)")
    }
    static func howToUndoPalette(_ backup: String) -> LocalizedText {
        LocalizedText(
            vi: "Để trả bảng màu về như trước: hi75ctl palette-restore \(backup)",
            en: "To restore the previous palette: hi75ctl palette-restore \(backup)")
    }

    // MARK: Command line: set, keyboard, restore, backups

    static func sleepTimerSetting(offset: Int, _ value: Int) -> LocalizedText {
        LocalizedText(
            vi: "cfg[\(offset)] hẹn giờ ngủ: \(value) (đơn vị 30 giây, 0 là không ngủ)",
            en: "cfg[\(offset)] sleep timer: \(value) (units of 30 seconds, 0 is never)")
    }
    static func knobModeSetting(offset: Int, _ value: Int) -> LocalizedText {
        LocalizedText(
            vi: "cfg[\(offset)] chế độ núm: \(value) (1 là đèn, 0 là âm lượng)",
            en: "cfg[\(offset)] knob mode: \(value) (1 is lighting, 0 is volume)")
    }
    static func debounceSetting(offset: Int, _ value: Int) -> LocalizedText {
        LocalizedText(
            vi: "cfg[\(offset)] chống dội phím: \(value) (chỉ xem)", en: "cfg[\(offset)] key debounce: \(value) (view only)")
    }
    static func backupRestored(_ id: String) -> LocalizedText {
        LocalizedText(vi: "Đã khôi phục bản sao lưu \(id).", en: "Restored backup \(id).")
    }
    static let noBackups = LocalizedText(vi: "Chưa có bản sao lưu nào.", en: "There are no backups yet.")
    static func backupLine(id: String, createdAt: String, effect: Int, _ reason: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "\(id)  \(createdAt)  hiệu ứng \(effect)  \(reason.vi)", en: "\(id)  \(createdAt)  effect \(effect)  \(reason.en)")
    }
    static func markedAsOriginal(_ line: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "\(line.vi)  [bản gốc]", en: "\(line.en)  [original]")
    }
    static func originalMissing(_ id: String) -> LocalizedText {
        LocalizedText(
            vi: "Không còn thấy bản gốc \(id). Không bản nào được lấy thay, và các bản cũ tạm thời không bị xóa.",
            en: "The original backup \(id) is missing. No other backup takes its place, and no old backups are deleted meanwhile.")
    }
    static let originalDamaged = LocalizedText(
        vi: "Bản gốc bị hỏng nên không dùng được. Không bản nào được lấy thay, và các bản cũ tạm thời không bị xóa.",
        en: "The original backup is damaged and can’t be used. No other backup takes its place, and no old backups are deleted meanwhile.")
    static func effectLine(_ effect: Int) -> LocalizedText {
        LocalizedText(vi: "Hiệu ứng: \(effect)", en: "Effect: \(effect)")
    }
    static func slotLine(brightness: Int, speed: Int, colour: Int) -> LocalizedText {
        LocalizedText(
            vi: "Độ sáng: \(brightness), tốc độ: \(speed), màu: \(colour)",
            en: "Brightness: \(brightness), speed: \(speed), color: \(colour)")
    }

    // MARK: Command line: selftest-write

    static func checksumBefore(_ sha: String) -> LocalizedText {
        LocalizedText(vi: "sha256 ban đầu:  \(sha)", en: "SHA-256 before: \(sha)")
    }
    static func checksumAfter(_ sha: String) -> LocalizedText {
        LocalizedText(vi: "sha256 cuối cùng: \(sha)", en: "SHA-256 after:  \(sha)")
    }
    static let checksumUnknown = LocalizedText(
        vi: "sha256 cuối cùng: không đọc được", en: "SHA-256 after:  could not be read")
    static func writtenAndVerified(_ change: String) -> LocalizedText {
        LocalizedText(vi: "Đã ghi và đọc lại đúng: \(change)", en: "Written and read back correctly: \(change)")
    }
    static let originalWrittenBack = LocalizedText(
        vi: "Đã ghi lại cấu hình ban đầu.", en: "The original configuration was written back.")
    static func selfTestPassed(_ size: Int) -> LocalizedText {
        LocalizedText(
            vi: "ĐẠT: cấu hình cuối cùng khớp ban đầu cả \(size) byte.",
            en: "PASSED: all \(size) bytes of the final configuration match the original.")
    }
    static let toggledButNotBack = LocalizedText(
        vi: "Đã đổi thử được một byte nhưng chưa trả lại được như cũ.",
        en: "One byte was changed as a test but could not be put back.")
    static func currentState(_ state: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "Trạng thái hiện tại: \(state.vi)", en: "Current state: \(state.en)")
    }
    static func howToGoBack(_ backup: String) -> LocalizedText {
        LocalizedText(
            vi: "Để trả về ban đầu: hi75ctl restore \(backup)", en: "To go back to the original: hi75ctl restore \(backup)")
    }
    static let nothingToToggle = LocalizedText(vi: "không có gì để đổi", en: "there is nothing to change")
    static func selfTestByteDiffers(offset: Int, _ value: UInt8) -> LocalizedText {
        LocalizedText(vi: "cfg[\(offset)] đang là \(value), cần 4", en: "cfg[\(offset)] is \(value) instead of 4")
    }
    static func selfTestByteInUse(_ effect: UInt8) -> LocalizedText {
        LocalizedText(
            vi: "hiệu ứng đang chạy (\(effect)) có thể đang dùng byte này",
            en: "the current effect (\(effect)) may be using this byte")
    }
    static let stateUnknown = LocalizedText(
        vi: "KHÔNG đọc lại được bàn phím nên không biết cấu hình đang ra sao.",
        en: "the keyboard COULD NOT be read, so its configuration is unknown.")
    static func stateIsOriginal(_ size: Int) -> LocalizedText {
        LocalizedText(
            vi: "bàn phím đang giữ đúng cấu hình ban đầu, khớp cả \(size) byte.",
            en: "the keyboard holds the original configuration; all \(size) bytes match.")
    }
    static func stateDiffers(_ count: Int, _ list: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "bàn phím KHÁC ban đầu ở \(count) byte: \(list.vi).",
            en: "the keyboard DIFFERS from the original. Changed bytes: \(count) (\(list.en)).")
    }
    static func byteNow(_ name: String, before: String, now: String) -> LocalizedText {
        LocalizedText(vi: "\(name) ban đầu \(before), hiện là \(now)", en: "\(name) was \(before), is now \(now)")
    }
}
