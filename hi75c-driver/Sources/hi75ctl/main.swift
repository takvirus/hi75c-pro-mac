import Foundation
import Hi75Core
import Hi75USB

ConsoleOutput.ignoreClosedPipes()

let language = Language.resolve(
    override: ProcessInfo.processInfo.environment[Language.environmentKey],
    preferences: PreferencesStore(directory: SystemKeyboard.supportDirectory).load())

let context = SystemKeyboard.commandLineContext(language: language, catchInterrupt: {
    let flag = InterruptFlag()
    flag.install()
    return { flag.isRaised }
})

exit(CLI(context: context).run(Array(CommandLine.arguments.dropFirst())))
