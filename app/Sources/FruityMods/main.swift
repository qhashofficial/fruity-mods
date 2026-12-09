// The entry point. One binary, two faces: a known first argument runs the command line, anything else (Finder adds
// -psn_…) the window.
import AppKit
import FruityModsKit

let arguments = Array(CommandLine.arguments.dropFirst())
let commandLine = arguments.first.map(CLI.commands.contains) ?? false
do {
    System.paths = try Paths.current()
} catch {
    // Not the installed app: the real folders stay untouched (Paths.current), so nothing else runs.
    FileHandle.standardError.write(Data("FruityMods: \(error.localizedDescription)\n".utf8))
    if !commandLine {
        NSApplication.shared.setActivationPolicy(.regular)
        let alert = NSAlert()
        alert.messageText = "This copy of Fruity Mods can't open your Fruity Mods folders"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
    exit(70)
}
if commandLine { exit(CLI.run(arguments)) }
FruityModsApp.main()
