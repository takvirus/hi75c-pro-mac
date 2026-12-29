import Foundation
import Hi75Core

/// The texts of the app around the page: the menus, the alerts, and what the bridge says when it
/// refuses. How to add one is described in `Hi75Core/Strings.swift`; the same tests read this file.
public enum AppStrings {
    // MARK: Refusals of the bridge

    static let untrustedSender = LocalizedText(
        vi: "Trang này không được dùng bàn phím.", en: "This page is not allowed to use the keyboard.")
    static let readOnly = LocalizedText(
        vi: "Chế độ kiểm tra chỉ đọc trạng thái bàn phím.", en: "Check mode only reads the state of the keyboard.")
    static let noReader = LocalizedText(
        vi: "Phần dùng bàn phím không dây không chạy trong lần mở này.",
        en: "The wireless part is not available in this session.")
    static let closing = LocalizedText(vi: "Ứng dụng đang đóng.", en: "The app is closing.")

    // MARK: Writing over the 2.4G receiver

    static let receiverWritesOff = LocalizedText(
        vi: "Chưa cho phép ghi qua đầu thu 2.4G. Bật ở mục Không dây của thẻ Bàn phím.",
        en: "Writing over the 2.4G receiver is not allowed. Turn it on in the Wireless section of the Keyboard tab.")
    static let notOnReceiver = LocalizedText(
        vi: "Bàn phím không nối qua đầu thu 2.4G. Chưa gửi gì.",
        en: "The keyboard is not connected through the 2.4G receiver. Nothing was sent.")
    static let receiverNoAccess = LocalizedText(
        vi: "macOS chưa cho Hi75C Pro quyền Giám sát đầu vào. Chưa ghi gì.",
        en: "macOS has not given Hi75C Pro the Input Monitoring permission. Nothing was written.")
    static let receiverNotOpened = LocalizedText(
        vi: "Không mở được đầu thu 2.4G. Rút ra cắm lại rồi thử lại. Chưa ghi gì.",
        en: "The 2.4G receiver could not be opened. Unplug it, plug it in again and try again. Nothing was written.")
    static let receiverNoBackup = LocalizedText(
        vi: "Chưa ghi gì: chưa có đường lùi. Cắm dây USB-C và tạo một bản sao lưu trước. Bản gốc cũng phải còn nguyên.",
        en: "Nothing was written: there is no way back yet. Connect the USB-C cable and make a backup first. The original backup must be intact, too.")
    static let keysInUse = LocalizedText(
        vi: "Phím đang được bấm nên chưa ghi gì. Thả tay khỏi bàn phím rồi thử lại.",
        en: "Keys are in use, so nothing was written. Take your hands off the keyboard and try again.")
    static let receiverNotAnswering = LocalizedText(
        vi: "Bàn phím không trả lời qua đầu thu 2.4G. Gõ một phím, hoặc gạt công tắc sang 2.4G, rồi thử lại. Chưa ghi gì.",
        en: "The keyboard does not answer over the 2.4G receiver. Press a key, or set its switch to 2.4G, and try again. Nothing was written.")
    static let receiverReadIncomplete = LocalizedText(
        vi: "Không đọc được trọn cài đặt của bàn phím, nên chưa ghi gì. Thử lại sau vài giây.",
        en: "The keyboard’s settings could not be read completely, so nothing was written. Try again in a few seconds.")
    static let receiverReadUnsteady = LocalizedText(
        vi: "Hai lần đọc liền nhau không giống nhau, nên chưa ghi gì. Thử lại sau vài giây.",
        en: "Two reads in a row were not the same, so nothing was written. Try again in a few seconds.")
    static let receiverNoJournal = LocalizedText(
        vi: "Không ghi được nhật ký thử nghiệm vào ổ đĩa, nên chưa gửi gì tới bàn phím.",
        en: "The log of the experiments could not be saved to disk, so nothing was sent to the keyboard.")
    static let labClosed = LocalizedText(
        vi: "Ứng dụng không mở vòng thử nghiệm 2. Chưa gửi gì.",
        en: "This build does not open round 2 of the experiments. Nothing was sent.")
    static let labLocked = LocalizedText(
        vi: "Các thử nghiệm đã khóa sau một kết quả ngoài dự kiến.",
        en: "The experiments are locked after an unexpected result.")
    static let labNotYet = LocalizedText(
        vi: "Thử nghiệm này chưa mở: còn tùy kết quả của thử nghiệm trước.",
        en: "This experiment is not open: that depends on what the one before it shows.")
    static let labNeedsRestart = LocalizedText(
        vi: "Trước thử nghiệm này phải tắt bàn phím rồi bật lại. Chưa gửi gì.",
        en: "Before this experiment the keyboard has to be switched off and on. Nothing was sent.")
    static let receiverWriteUnchanged = LocalizedText(
        vi: "Chưa lưu: bàn phím không nhận cài đặt mới và vẫn giữ cài đặt cũ.",
        en: "Not saved: the keyboard did not take the new settings and still has the old ones.")
    static let receiverWriteUndone = LocalizedText(
        vi: "Chưa lưu: ghi qua đầu thu 2.4G không đúng như mong muốn. Đã đưa về cài đặt cũ và đọc lại đúng.",
        en: "Not saved: the write over the 2.4G receiver did not come out right. The old settings were put back and read back correctly.")
    static let receiverWriteUnknown = LocalizedText(
        vi: "Không chắc bàn phím đang giữ cài đặt nào. Hãy cắm dây USB-C và khôi phục một bản ở mục Sao lưu và khôi phục của thẻ Bàn phím.",
        en: "It is not certain which settings the keyboard has now. Connect the USB-C cable and restore a backup in the Backups and restore section of the Keyboard tab.")

    // MARK: The census over Bluetooth

    static let censusNotOnBluetooth = LocalizedText(
        vi: "Bàn phím không nối qua Bluetooth. Chưa đọc gì.",
        en: "The keyboard is not connected over Bluetooth. Nothing was read.")
    static let censusNoAccess = LocalizedText(
        vi: "macOS chưa cho Hi75C Pro quyền Giám sát đầu vào. Chưa đọc gì.",
        en: "macOS has not given Hi75C Pro the Input Monitoring permission. Nothing was read.")
    static let censusIsRunning = LocalizedText(vi: "Đang đọc nhiều lần rồi.", en: "The repeated reading is already running.")

    // MARK: Malformed requests. Go into `Hi75Error.invalidParams`.

    static let needsMethodAndParams = LocalizedText(
        vi: "cần một đối tượng gồm method và params", en: "an object with method and params is needed")
    static let missingMethod = LocalizedText(vi: "thiếu tên phương thức", en: "the method name is missing")
    static let paramsNotObject = LocalizedText(
        vi: "params phải là một đối tượng JSON", en: "params must be a JSON object")
    static func takesNoKeys(_ method: String) -> LocalizedText {
        LocalizedText(vi: "\(method) không nhận khóa nào", en: "\(method) does not take any keys")
    }
    static let needsLanguage = LocalizedText(
        vi: "language phải là vi hoặc en", en: "language must be vi or en")
    static let needsPageBusy = LocalizedText(
        vi: "cần đúng hai khóa isOn và hasChoices, mỗi khóa là true hoặc false", en: "exactly two keys are needed: isOn and hasChoices, each true or false")
    static let needsSwitch = LocalizedText(
        vi: "cần đúng một khóa isOn là true hoặc false", en: "exactly one key is needed: isOn, true or false")
    // MARK: Writing over Bluetooth. The first ones are also shown while nothing was asked for, so they
    // do not say what was sent.

    static let bluetoothWritesOff = LocalizedText(
        vi: "Chưa cho phép ghi qua Bluetooth.", en: "Writing over Bluetooth is not allowed.")
    static let notOnBluetooth = LocalizedText(vi: "Bàn phím không nối qua Bluetooth.", en: "The keyboard is not connected over Bluetooth.")
    static let bluetoothNoAccess = LocalizedText(
        vi: "macOS chưa cho Hi75C Pro quyền Giám sát đầu vào.", en: "macOS has not given Hi75C Pro the Input Monitoring permission.")
    static let bluetoothNoBackup = LocalizedText(
        vi: "Chưa có đường lùi. Cắm dây USB-C và tạo một bản sao lưu trước. Bản gốc cũng phải còn nguyên.",
        en: "There is no way back yet. Connect the USB-C cable and make a backup first. The original must be intact, too.")
    static let bluetoothNotOpened = LocalizedText(
        vi: "Không mở được bàn phím qua Bluetooth. Chưa gửi gì.", en: "The keyboard could not be opened over Bluetooth. Nothing was sent.")
    static let bluetoothLocked = LocalizedText(
        vi: "Ghi qua Bluetooth đã khóa sau một kết quả không như dự kiến.", en: "Writing over Bluetooth is locked after a result that was not expected.")
    static let bluetoothNotSaved = LocalizedText(
        vi: "Chưa lưu được kết quả mới nhất, nên ứng dụng không ghi thêm gì qua Bluetooth.",
        en: "The newest result could not be saved, so the app writes nothing more over Bluetooth.")
    static let bluetoothNotYet = LocalizedText(
        vi: "Cần chạy B1 trước, rồi chuyển sang 2.4G một lần để ứng dụng đọc lại trọn cài đặt.",
        en: "B1 has to be run first. Then switch to 2.4G once so that the app can read all the settings again.")
    static let bluetoothNotGathered = LocalizedText(
        vi: "Chưa đủ dữ liệu để ghi: xem mục Đã gom được gì.", en: "There is not enough to write yet: see What was gathered.")
    static let bluetoothNotAsShown = LocalizedText(
        vi: "Cài đặt gom được đã khác với bảng bạn vừa xem. Chưa gửi gì. Hãy xem lại bảng.",
        en: "What was gathered is no longer what the table showed. Nothing was sent. Look at the table again.")
    static let bluetoothGameMode = LocalizedText(
        vi: "Đang ở hiệu ứng 18, chế độ chơi game. Đổi sang hiệu ứng khác bằng Fn + \\, rồi đọc lại.",
        en: "Effect 18, the game mode, is on. Change to another effect with Fn + \\, then read again.")
    static let bluetoothReconnected = LocalizedText(
        vi: "Bàn phím đã nối lại Bluetooth từ lần đọc trước. Chưa gửi gì. Hãy đọc lại.",
        en: "The keyboard has reconnected over Bluetooth since it was read. Nothing was sent. Read it again.")
    static let bluetoothKeysInUse = LocalizedText(
        vi: "Có phím được bấm sau lần đọc. Chưa gửi gì. Hãy đọc lại và đừng chạm bàn phím cho tới khi ghi xong.",
        en: "A key was used after the reading. Nothing was sent. Read again, and do not touch the keyboard until the write is over.")
    static let bluetoothNotAnswering = LocalizedText(
        vi: "Bàn phím không trả lời đủ khi kiểm tra ngay trước lúc ghi. Chưa gửi gì.",
        en: "The keyboard did not answer fully when checked right before the write. Nothing was sent.")
    static let bluetoothChanged = LocalizedText(
        vi: "Cài đặt đã đổi từ lần đọc trước. Chưa gửi gì. Hãy đọc lại.",
        en: "The settings have changed since they were read. Nothing was sent. Read them again.")

    static let bluetoothLightingOff = LocalizedText(
        vi: "Chưa cho phép đổi đèn qua Bluetooth. Bật ở mục Không dây của thẻ Bàn phím.",
        en: "Changing the lighting over Bluetooth is not allowed. Switch it on in the Wireless section of the Keyboard tab.")
    static let bluetoothLightingHeld = LocalizedText(
        vi: "Lần đổi đèn trước kết thúc không rõ ràng. Hãy chuyển bàn phím sang 2.4G một lần để ứng dụng đọc lại trọn cài đặt.",
        en: "The last change of the lighting did not end clearly. Switch the keyboard to 2.4G once so that the app can read all the settings again.")
    static let bluetoothLightingReview = LocalizedText(
        vi: "Lần đọc trọn gần nhất có những byte khác với những gì ứng dụng đã ghi. Hãy xem các byte đó ở thẻ Đèn trước.",
        en: "The last whole read differs at some bytes from what the app wrote. Look at them on the Lighting tab first.")
    static let bluetoothLightingNothingKnown = LocalizedText(
        vi: "Ứng dụng chưa biết trọn cài đặt của bàn phím. Hãy chuyển bàn phím sang 2.4G một lần.",
        en: "The app does not know all the settings of the keyboard yet. Switch the keyboard to 2.4G once.")
    static let bluetoothLightingStale = LocalizedText(
        vi: "Có cài đặt đã được đổi ngay trên bàn phím, hoặc lần đổi đèn trước chưa có tác dụng. Chưa gửi gì. Hãy chuyển bàn phím sang 2.4G một lần.",
        en: "A setting was changed on the keyboard itself, or the last lighting change did not take effect. Nothing was sent. Switch the keyboard to 2.4G once.")
    static let bluetoothLightingGameMode = LocalizedText(
        vi: "Hiệu ứng 18 là chế độ chơi game và không đổi được qua Bluetooth. Chưa gửi gì.",
        en: "Effect 18 is the game mode and cannot be changed over Bluetooth. Nothing was sent.")
    static let bluetoothLightingOtherKeyboard = LocalizedText(
        vi: "Đây là một bàn phím khác với bàn phím ứng dụng đã đọc. Chưa gửi gì. Hãy chuyển bàn phím này sang 2.4G một lần.",
        en: "This is not the keyboard that the app has read. Nothing was sent. Switch this keyboard to 2.4G once.")
    static let bluetoothLightingKeysInUse = LocalizedText(
        vi: "Có phím đang được bấm. Chưa gửi gì. Hãy ngừng gõ một chút rồi thử lại.",
        en: "A key was in use. Nothing was sent. Stop typing for a moment and try again.")
    static let bluetoothLightingNothingToReview = LocalizedText(vi: "Không có gì cần xem lại.", en: "There is nothing to look at.")

    static let needsBluetoothExperiment = LocalizedText(
        vi: "cần đúng hai khóa: experiment là B1 hoặc B2, block là khối đã hiện cho người dùng xem",
        en: "exactly two keys are needed: experiment, which is B1 or B2, and block, the block the user was shown")
    static let needsExperiment = LocalizedText(
        vi: "cần khóa experiment là Y1, Y2 hoặc Y3, và nếu đã tắt bật bàn phím thì thêm isRestarted là true hoặc false",
        en: "experiment is needed, one of Y1, Y2, Y3, and if the keyboard was switched off and on also isRestarted, true or false")
    static let needsLighting = LocalizedText(
        vi: "chỉ nhận effectId, brightness, speed và color, đều là số nguyên",
        en: "only effectId, brightness, speed, and color are taken, all whole numbers")
    static let needsSetupProgress = LocalizedText(
        vi: "cần đúng hai khóa: step là tên một bước hoặc null, isComplete là true hoặc false",
        en: "exactly two keys are needed: step, a step name or null, and isComplete, true or false")

    // MARK: The app itself: the item in the menu bar, and opening at login

    static let loginNeedsMenuBar = LocalizedText(
        vi: "Chỉ mở cùng máy được khi đang giữ ứng dụng trên thanh menu.",
        en: "The app can open at login only while it is kept in the menu bar.")
    static let loginAlreadyRegistered = LocalizedText(
        vi: "macOS nói ứng dụng đã có trong danh sách, nhưng lại không báo là đang bật.",
        en: "macOS says the app is on the list already, but does not report it as on.")
    static let loginDenied = LocalizedText(
        vi: "Mục này đang tắt trong Cài đặt hệ thống, Cài đặt chung, Mục đăng nhập. Hãy bật ở đó.",
        en: "It is switched off in System Settings, General, Login Items. Turn it on there.")
    static let loginSignature = LocalizedText(
        vi: "macOS không chấp nhận chữ ký của ứng dụng này.", en: "macOS does not accept the signature of this app.")
    static let loginNotRegistered = LocalizedText(
        vi: "macOS không thấy ứng dụng trong danh sách.", en: "macOS does not find the app on the list.")
    static func loginNotTaken(_ status: LoginItemStatus) -> LocalizedText {
        LocalizedText(vi: "macOS không báo lỗi nhưng cũng không nhận (\(status.rawValue)).", en: "macOS reported no error, but did not take it (\(status.rawValue)).")
    }
    static func loginRefused(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(vi: "macOS không cho mở ứng dụng khi đăng nhập. \(reason.vi)", en: "macOS did not allow the app to open at login. \(reason.en)")
    }
    static func loginNotLeft(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "macOS chưa bỏ được ứng dụng khỏi danh sách mở khi đăng nhập. Hãy bỏ trong Cài đặt hệ thống, phần Mục đăng nhập. \(reason.vi)",
            en: "macOS could not take the app off the list of login items. Remove it in System Settings, under Login Items. \(reason.en)")
    }

    // MARK: The menu of the item in the menu bar; for the words it has from the page see `PageText`

    static let openApp = LocalizedText(vi: "Mở Hi75C Pro", en: "Open Hi75C Pro")
    /// What was chosen is no longer what the menu offers.
    static let menuOutOfDate = LocalizedText(vi: "Bàn phím vừa có thay đổi. Hãy mở lại menu này.", en: "Something has changed meanwhile. Open this menu again.")
    static let choiceNotSent = LocalizedText(
        vi: "Có thay đổi chọn trong cửa sổ chưa được gửi đến bàn phím.", en: "A change made in the window was not sent to the keyboard.")
    /// To the page, whose choice came while the menu was writing; and to either of them.
    static let menuIsWriting = LocalizedText(
        vi: "Menu trên thanh menu đang đổi đèn nên lựa chọn này chưa được gửi. Hãy chọn lại.",
        en: "The menu in the menu bar is changing the lighting, so this choice was not sent. Choose it again.")
    static let writeUnderWay = LocalizedText(vi: "Đang ghi vào bàn phím. Hãy thử lại khi ghi xong.", en: "The keyboard is being written to. Try again when that is over.")

    // MARK: Alerts

    public static let pageNotLoaded = LocalizedText(vi: "Không mở được giao diện", en: "The window could not be loaded")
    public static func pageNotLoadedDetail(_ reason: LocalizedText) -> LocalizedText {
        LocalizedText(
            vi: "Ứng dụng có thể đã bị thiếu tệp. Hãy cài lại ứng dụng.\n\(reason.vi)",
            en: "Some of the app’s files may be missing. Reinstall the app.\n\(reason.en)")
    }
    public static let notReopened = LocalizedText(vi: "Chưa mở lại được ứng dụng", en: "The app could not be reopened")
    public static let notReopenedDetail = LocalizedText(
        vi: "Hãy tự thoát Hi75C Pro rồi mở lại từ thư mục Ứng dụng.",
        en: "Quit Hi75C Pro yourself, then open it again from the Applications folder.")
    public static let close = LocalizedText(vi: "Đóng", en: "Close")

    // MARK: Launch options

    static func missingValue(after option: String) -> LocalizedText {
        LocalizedText(vi: "Thiếu giá trị sau \(option).", en: "Missing value after \(option).")
    }
    static func noTab(_ name: String) -> LocalizedText {
        LocalizedText(vi: "Không có thẻ \"\(name)\".", en: "There is no tab \"\(name)\".")
    }
    static func noLanguage(_ name: String) -> LocalizedText {
        LocalizedText(vi: "Không có ngôn ngữ \"\(name)\".", en: "There is no language \"\(name)\".")
    }
    static func noSetupStep(_ name: String) -> LocalizedText {
        LocalizedText(vi: "Hướng dẫn cài đặt không có bước \"\(name)\".", en: "The setup guide has no step \"\(name)\".")
    }
    static let tabOrSetup = LocalizedText(
        vi: "Không dùng --smoke-tab cùng --smoke-setup: hướng dẫn che các thẻ.",
        en: "--smoke-tab can’t be used with --smoke-setup: the guide covers the tabs.")
    static let listenSecondsRange = LocalizedText(
        vi: "--listen-seconds phải là số nguyên từ 1 đến 120.", en: "--listen-seconds must be a whole number from 1 to 120.")
    static let requestValues = LocalizedText(
        vi: "--request chỉ nhận battery hoặc config.", en: "--request takes only battery or config.")
    static func unknownArgument(_ argument: String) -> LocalizedText {
        LocalizedText(vi: "Không hiểu tham số \"\(argument)\".", en: "Unknown argument \"\(argument)\".")
    }
    static let smokeOptionsAlone = LocalizedText(
        vi: "--smoke-tab, --smoke-setup, --smoke-language, --smoke-small và --smoke-visibility chỉ dùng cùng --smoke.",
        en: "--smoke-tab, --smoke-setup, --smoke-language, --smoke-small, and --smoke-visibility can only be used with --smoke.")
    static let probeWithSmoke = LocalizedText(
        vi: "Không dùng --hid-probe cùng --smoke.", en: "--hid-probe can’t be used with --smoke.")
    static let probeOptionsAlone = LocalizedText(
        vi: "--listen-seconds và --request chỉ dùng cùng --hid-probe.",
        en: "--listen-seconds and --request can only be used with --hid-probe.")
}

/// Why the menu of the item in the menu bar offers no change. One short line each: a menu is as wide as its
/// longest one, and the page has the whole story.
enum MenuReason: CaseIterable, Error, Sendable {
    case looking, reading, writing, pageBusy, setup, old
    case statusFailed, unplugged, modelOther, modelUnknown, notCalibrated, notWhole, noSlots, readFailed
    case noAccess, noAnswer, wirelessNotCalibrated, bluetoothOff, receiverOff
    case airLocked, airUnsaved, airUnknown, airReview, airGameMode

    var text: LocalizedText {
        switch self {
        case .looking: return PageText.noticeLooking.text
        case .reading: return PageText.noticeReadingLighting.text
        case .writing: return PageText.writing.text
        case .pageBusy: return LocalizedText(vi: "Cửa sổ ứng dụng đang làm dở một việc với bàn phím.", en: "The app window is busy with the keyboard.")
        case .setup: return LocalizedText(vi: "Hãy làm xong phần cài đặt trong ứng dụng.", en: "Finish the setup in the app.")
        case .old: return LocalizedText(vi: "Hãy đóng rồi mở lại menu để đổi đèn.", en: "Open the menu again to change the lighting.")
        case .statusFailed: return LocalizedText(vi: "Chưa hỏi được bàn phím. Hãy mở ứng dụng.", en: "Could not reach the keyboard. Open the app.")
        case .unplugged: return LocalizedText(
            vi: "Cắm dây USB-C và gạt bàn phím sang chế độ dây.", en: "Connect the cable and set the keyboard to wired mode.")
        case .modelOther: return PageText.modelOther.text
        case .modelUnknown: return PageText.modelUnknown.text
        case .notCalibrated: return LocalizedText(vi: "Cần đo bàn phím một lần. Hãy mở ứng dụng.", en: "Calibrate the keyboard once. Open the app.")
        case .notWhole: return LocalizedText(vi: "Cài đặt đọc về chưa trọn vẹn. Hãy mở ứng dụng.", en: "The settings did not arrive whole. Open the app.")
        case .noSlots: return PageText.stateNoSlots.text
        case .readFailed: return LocalizedText(vi: "Chưa đọc được cài đặt đèn. Hãy mở ứng dụng.", en: "Could not read the lighting. Open the app.")
        case .noAccess: return LocalizedText(vi: "Ứng dụng cần thêm một quyền. Hãy mở ứng dụng.", en: "The app needs one more permission. Open the app.")
        case .noAnswer: return LocalizedText(vi: "Bàn phím chưa trả lời. Hãy bấm một phím bất kỳ.", en: "The keyboard did not answer. Press any key on it.")
        case .wirelessNotCalibrated: return LocalizedText(
            vi: "Cần cắm dây để đo bàn phím. Hãy mở ứng dụng.", en: "Connect the cable to calibrate. Open the app.")
        case .bluetoothOff: return LocalizedText(vi: "Đổi đèn qua Bluetooth đang tắt. Hãy mở ứng dụng.", en: "Changes over Bluetooth are off. Open the app.")
        case .receiverOff: return LocalizedText(vi: "Đổi đèn qua 2.4G đang tắt. Hãy mở ứng dụng.", en: "Changes over 2.4G are off. Open the app.")
        case .airLocked: return LocalizedText(vi: "Ghi qua Bluetooth đã khóa. Hãy mở ứng dụng.", en: "Writing over Bluetooth is locked. Open the app.")
        case .airUnsaved: return LocalizedText(vi: "Chưa lưu được kết quả gần nhất. Hãy mở ứng dụng.", en: "The last result could not be saved. Open the app.")
        case .airUnknown: return LocalizedText(vi: "Gạt bàn phím sang 2.4G một lần rồi gạt lại.", en: "Switch the keyboard to 2.4G once, then back.")
        case .airReview: return LocalizedText(vi: "Có vài byte cần xem lại. Hãy mở ứng dụng.", en: "Some bytes need a look first. Open the app.")
        case .airGameMode: return LocalizedText(
            vi: "Đang ở chế độ game: bấm Fn + \\, rồi qua 2.4G một lần.", en: "Game mode is on: press Fn + \\, then use 2.4G once.")
        }
    }
}

/// The titles in the menu bar. `MainMenu` takes nothing else, so there is no menu item without
/// both languages. The English ones are those of macOS.
public enum MenuText: CaseIterable, Sendable {
    case about, setup, hide, hideOthers, showAll, quit
    case edit, undo, redo, cut, copy, paste, selectAll
    case window, minimize, zoom, close

    public var text: LocalizedText {
        switch self {
        case .about: return LocalizedText(vi: "Giới thiệu Hi75C Pro", en: "About Hi75C Pro")
        case .setup: return LocalizedText(vi: "Hướng dẫn cài đặt…", en: "Setup Guide…")
        case .hide: return LocalizedText(vi: "Ẩn Hi75C Pro", en: "Hide Hi75C Pro")
        case .hideOthers: return LocalizedText(vi: "Ẩn ứng dụng khác", en: "Hide Others")
        case .showAll: return LocalizedText(vi: "Hiện tất cả", en: "Show All")
        case .quit: return LocalizedText(vi: "Thoát Hi75C Pro", en: "Quit Hi75C Pro")
        case .edit: return LocalizedText(vi: "Sửa", en: "Edit")
        case .undo: return LocalizedText(vi: "Hoàn tác", en: "Undo")
        case .redo: return LocalizedText(vi: "Làm lại", en: "Redo")
        case .cut: return LocalizedText(vi: "Cắt", en: "Cut")
        case .copy: return LocalizedText(vi: "Sao chép", en: "Copy")
        case .paste: return LocalizedText(vi: "Dán", en: "Paste")
        case .selectAll: return LocalizedText(vi: "Chọn tất cả", en: "Select All")
        case .window: return LocalizedText(vi: "Cửa sổ", en: "Window")
        case .minimize: return LocalizedText(vi: "Thu nhỏ", en: "Minimize")
        case .zoom: return LocalizedText(vi: "Phóng to", en: "Zoom")
        case .close: return LocalizedText(vi: "Đóng", en: "Close")
        }
    }
}

/// The words of the page that the menu of the item in the menu bar uses as well. The raw values are the
/// keys of the page's table in `strings.js`, and a test compares the two, letter for letter.
enum PageText: String, CaseIterable, Sendable {
    // The line about the connection
    case connectionLooking = "connection.looking"
    case connectionWired = "connection.wired"
    case connectionBluetooth = "connection.bluetooth"
    case connectionReceiver = "connection.receiver"
    case connectionReceiverSilent = "connection.receiverSilent"
    case connectionNone = "connection.none"
    case batteryPercent = "battery.percent"
    case batteryPercentOnPower = "battery.percentOnPower"
    case batteryOnPower = "battery.onPower"
    case batteryUnknown = "battery.unknown"
    case pillOld = "pill.old"
    case setupBluetoothDenied = "setup.bluetooth.denied"
    // The two submenus
    case lightEffects = "light.effects"
    case brightness
    case off
    case effectOff = "effect.off"
    case effectFixedOn = "effect.fixedOn"
    case effectBreathe = "effect.breathe"
    case effectRainbow = "effect.rainbow"
    case effectFlashAway = "effect.flashAway"
    case effectRaindrops = "effect.raindrops"
    case effectRainbowWheel = "effect.rainbowWheel"
    case effectRipples = "effect.ripples"
    case effectStars = "effect.stars"
    case effectSnake = "effect.snake"
    case effectNeon = "effect.neon"
    case effectReaction = "effect.reaction"
    case effectSineWave = "effect.sineWave"
    case effectWindmill = "effect.windmill"
    case effectWaterfall = "effect.waterfall"
    case effectBlossoming = "effect.blossoming"
    case effectGame = "effect.game"
    // Why nothing can be changed
    case noticeLooking = "notice.looking"
    case noticeReadingLighting = "notice.readingLighting"
    case writing
    case modelOther = "model.other"
    case modelUnknown = "model.unknown"
    case stateNoSlots = "state.noSlots"
    // What went wrong
    case notSaved
    case airOutcomeApplied = "air.outcome.applied"
    case airOutcomeSent = "air.outcome.sent"
    case airOutcomeNotApplied = "air.outcome.notApplied"
    case airOutcomeNotConfirmed = "air.outcome.notConfirmed"
    case airOutcomeChanged = "air.outcome.changed"
    case airOutcomeHeld = "air.outcome.held"
    case airOutcomeUnexpected = "air.outcome.unexpected"

    /// A value goes in the place of its `{name}`.
    func text(_ values: [String: LocalizedText] = [:]) -> LocalizedText {
        values.reduce(text) { text, value in
            LocalizedText { text[$0].replacingOccurrences(of: "{\(value.key)}", with: value.value[$0]) }
        }
    }

    var text: LocalizedText {
        switch self {
        case .connectionLooking: return LocalizedText(vi: "Đang tìm…", en: "Looking…")
        case .connectionWired: return LocalizedText(vi: "Đã nối dây", en: "Wired")
        case .connectionBluetooth: return LocalizedText(vi: "Bluetooth", en: "Bluetooth")
        case .connectionReceiver: return LocalizedText(vi: "2.4G", en: "2.4G")
        case .connectionReceiverSilent: return LocalizedText(vi: "2.4G, không trả lời", en: "2.4G, no answer")
        case .connectionNone: return LocalizedText(vi: "Chưa nối dây", en: "Not connected")
        case .batteryPercent: return LocalizedText(vi: "Pin {percent}%", en: "Battery {percent}%")
        case .batteryPercentOnPower: return LocalizedText(vi: "Pin {percent}%, có nguồn USB", en: "Battery {percent}%, on USB power")
        case .batteryOnPower: return LocalizedText(vi: "Đang có nguồn USB", en: "On USB power")
        case .batteryUnknown: return LocalizedText(vi: "Pin không rõ (số {value})", en: "Battery unknown ({value})")
        case .pillOld: return LocalizedText(vi: "{text} (cũ)", en: "{text} (old)")
        case .setupBluetoothDenied: return LocalizedText(
            vi: "Chưa có quyền “Giám sát đầu vào”.",
            en: "The “Input Monitoring” permission is not on.")
        case .lightEffects: return LocalizedText(vi: "Hiệu ứng", en: "Effects")
        case .brightness: return LocalizedText(vi: "Độ sáng", en: "Brightness")
        case .off: return LocalizedText(vi: "Tắt", en: "Off")
        case .effectOff: return LocalizedText(vi: "Tắt đèn", en: "Off")
        case .effectFixedOn: return LocalizedText(vi: "Sáng đều", en: "Fixed on")
        case .effectBreathe: return LocalizedText(vi: "Thở", en: "Breathe")
        case .effectRainbow: return LocalizedText(vi: "Cầu vồng", en: "Rainbow")
        case .effectFlashAway: return LocalizedText(vi: "Loé tắt", en: "Flash away")
        case .effectRaindrops: return LocalizedText(vi: "Mưa rơi", en: "Raindrops")
        case .effectRainbowWheel: return LocalizedText(vi: "Bánh xe cầu vồng", en: "Rainbow wheel")
        case .effectRipples: return LocalizedText(vi: "Gợn sóng", en: "Ripples shining")
        case .effectStars: return LocalizedText(vi: "Sao lấp lánh", en: "Stars twinkle")
        case .effectSnake: return LocalizedText(vi: "Rắn săn mồi", en: "Retro snake")
        case .effectNeon: return LocalizedText(vi: "Dòng neon", en: "Neon stream")
        case .effectReaction: return LocalizedText(vi: "Phản ứng khi gõ", en: "Reaction")
        case .effectSineWave: return LocalizedText(vi: "Sóng sin", en: "Sine wave")
        case .effectWindmill: return LocalizedText(vi: "Cối xay gió", en: "Rotating windmill")
        case .effectWaterfall: return LocalizedText(vi: "Thác màu", en: "Colorful waterfall")
        case .effectBlossoming: return LocalizedText(vi: "Hoa nở", en: "Blossoming")
        case .effectGame: return LocalizedText(vi: "Chế độ game", en: "Game mode")
        case .noticeLooking: return LocalizedText(vi: "Đang tìm bàn phím…", en: "Looking for the keyboard…")
        case .noticeReadingLighting: return LocalizedText(vi: "Đang đọc cài đặt đèn…", en: "Reading the lighting settings…")
        case .writing: return LocalizedText(vi: "Đang ghi…", en: "Writing…")
        case .modelOther: return LocalizedText(vi: "Đây không phải Hi75C Pro", en: "This is not a Hi75C Pro")
        case .modelUnknown: return LocalizedText(vi: "Chưa nhận ra bàn phím này", en: "This keyboard was not recognized")
        case .stateNoSlots: return LocalizedText(
            vi: "Chưa đọc được cài đặt của từng hiệu ứng.",
            en: "The settings of the effects could not be read.")
        case .notSaved: return LocalizedText(vi: "Chưa lưu. {reason}", en: "Not saved. {reason}")
        case .airOutcomeApplied: return LocalizedText(
            vi: "Đã đổi lúc {time}: bàn phím xác nhận đủ mười gói, và đọc lại đúng.",
            en: "Changed at {time}: the keyboard confirmed all ten packets, and they read back correctly.")
        case .airOutcomeSent: return LocalizedText(
            vi: "Đã gửi lúc {time}: bàn phím xác nhận đủ mười gói, nhưng ứng dụng chưa đọc lại được phần vừa đổi, có thể vì bạn đang gõ. Hãy nhìn đèn trên bàn phím.",
            en: "Sent at {time}: the keyboard confirmed all ten packets, but the app could not read the changed part back, perhaps because you were typing. Look at the lighting on the keyboard.")
        case .airOutcomeNotApplied: return LocalizedText(
            vi: "Không đổi được lúc {time}: bàn phím xác nhận đủ mười gói nhưng vẫn giữ cài đặt cũ.",
            en: "Not changed at {time}: the keyboard confirmed all ten packets but still has the old settings.")
        case .airOutcomeNotConfirmed: return LocalizedText(
            vi: "Không đổi được lúc {time}: có gói không được xác nhận, hoặc có phím bị giữ, nên ứng dụng dừng trước gói cuối. Cài đặt cũ chưa bị thay.",
            en: "Not changed at {time}: a packet was not confirmed, or a key was held down, so the app stopped before the last packet. The old settings were not replaced.")
        case .airOutcomeChanged: return LocalizedText(
            vi: "Lúc {time}, trong khi ứng dụng đọc lại, có cài đặt được đổi ngay trên bàn phím. Hãy gạt sang 2.4G một lần.",
            en: "At {time}, while the app was reading back, a setting was changed on the keyboard itself. Switch the keyboard to 2.4G once.")
        case .airOutcomeHeld: return LocalizedText(
            vi: "Lúc {time} chưa rõ bàn phím đã nhận cài đặt nào. Ứng dụng không ghi thêm cho tới khi đọc trọn qua 2.4G.",
            en: "At {time} it was not clear which settings the keyboard took. The app writes nothing more until it has read everything over 2.4G.")
        case .airOutcomeUnexpected: return LocalizedText(
            vi: "Lúc {time} đọc lại thấy cài đặt không giống trước khi ghi, cũng không giống phần đã gửi. Ghi qua Bluetooth đã khóa.",
            en: "At {time} the settings read back were neither the ones before the write nor the ones sent. Writing over Bluetooth is locked.")
        }
    }
}
