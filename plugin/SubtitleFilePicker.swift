import AppKit
import UniformTypeIdentifiers

// Read inside the process that presents the panel: passing only its URL to the
// background Python process does not transfer macOS file access permission.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
app.activate(ignoringOtherApps: true)
let panel = NSOpenPanel()
panel.title = "选择字幕 Excel"
panel.prompt = "读取字幕"
panel.allowedContentTypes = [UTType(filenameExtension: "xlsx")!]
panel.allowsMultipleSelection = false
panel.canChooseDirectories = false
guard panel.runModal() == .OK, let url = panel.url else { exit(2) }
let scoped = url.startAccessingSecurityScopedResource()
defer { if scoped { url.stopAccessingSecurityScopedResource() } }
do {
    let data = try Data(contentsOf: url)
    try FileHandle.standardOutput.write(contentsOf: data)
} catch {
    FileHandle.standardError.write(Data("无法读取所选 Excel：\(error.localizedDescription)".utf8))
    exit(1)
}
