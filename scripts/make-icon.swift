import Foundation

// Keep the original one-file entry point while sharing artwork with the DMG.
guard CommandLine.arguments.count == 2 else {
    fputs("usage: make-icon.swift <output.tiff>\n", stderr)
    exit(2)
}
let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let generator = Process()
generator.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
generator.arguments = ["swift", project.appendingPathComponent("installer/dmg/Artwork.swift").path,
                       "--template", CommandLine.arguments[1]]
try generator.run()
generator.waitUntilExit()
exit(generator.terminationStatus)
