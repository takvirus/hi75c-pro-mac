import AppKit
import Hi75AppSupport
import Hi75Core
import Hi75USB

ConsoleOutput.ignoreClosedPipes()

let preferences = PreferencesStore(directory: SystemKeyboard.supportDirectory)
var language = Language.resolve(preferences: preferences.load())

let options: LaunchOptions
do { options = try LaunchOptions(arguments: Array(CommandLine.arguments.dropFirst())) } catch {
    try? ConsoleOutput.write(error.message[language], to: .standardError)
    exit(64)
}

if let chosen = options.smoke?.language { language = chosen }

let app = NSApplication.shared
let delegate = AppDelegate(options: options, language: language, store: preferences)
app.delegate = delegate
// A check runs unattended: no Dock icon, and it does not take the focus from anyone.
app.setActivationPolicy(options.isUnattended ? .accessory : .regular)
app.run()
