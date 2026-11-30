import AppKit

struct InstallError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func runCommand(_ arguments: [String], allowFailure: Bool = false) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: arguments[0])
    process.arguments = Array(arguments.dropFirst())
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: output, as: UTF8.self)
    if process.terminationStatus != 0 && !allowFailure {
        throw InstallError(message: text.isEmpty ? "安装操作失败（\(process.terminationStatus)）。" : text)
    }
    return text
}

func install(payload: URL, home: URL, userID: uid_t,
             serviceCommand: ([String], Bool) throws -> String = runCommand) throws {
    let fm = FileManager.default
    #if arch(arm64)
    let architecture = "arm64"
    #else
    let architecture = "x86_64"
    #endif
    let fusion = home.appendingPathComponent("Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion")
    let tool = fusion.appendingPathComponent("DaVinciSubtitleTool")
    let scripts = fusion.appendingPathComponent("Scripts/Utility")
    let agent = home.appendingPathComponent("Library/LaunchAgents/com.davinci-subtitle-tool.helper.plist")
    let domain = "gui/\(userID)"
    let stage = fusion.appendingPathComponent(".subtitle-install-\(UUID().uuidString)")
    try fm.createDirectory(at: stage, withIntermediateDirectories: true)
    var removeStage = true
    defer { if removeStage { try? fm.removeItem(at: stage) } }

    let prepared = stage.appendingPathComponent("prepared")
    try fm.createDirectory(at: prepared, withIntermediateDirectories: true)
    let files = ["subtitle_helper.py", "subtitle_import.py", "DaVinci Subtitle Export.lua", "DaVinci Subtitle Replace.lua"]
    for file in files {
        try fm.copyItem(at: payload.appendingPathComponent(file), to: prepared.appendingPathComponent(file))
    }
    let runtime = prepared.appendingPathComponent("runtime")
    try fm.copyItem(at: payload.appendingPathComponent("runtime/\(architecture)"), to: runtime)
    let picker = prepared.appendingPathComponent("SubtitleFilePicker.app")
    try fm.copyItem(at: payload.appendingPathComponent("SubtitleFilePicker.app"), to: picker)
    _ = try runCommand([runtime.appendingPathComponent("bin/python3").path, "-B", "-I", "-c",
                        "import argparse,base64,io,os,pathlib,plistlib,re,shutil,subprocess,tempfile,time,xml.etree.ElementTree,zipfile,zlib; print('OK')"])
    _ = try runCommand(["/usr/bin/codesign", "--verify", "--deep", "--strict", picker.path])

    let configuration: [String: Any] = [
        "Label": "com.davinci-subtitle-tool.helper",
        "ProgramArguments": [tool.appendingPathComponent("runtime/bin/python3").path, "-B", "-E", "-s",
                             tool.appendingPathComponent("subtitle_helper.py").path, "--root", tool.path, "--once"],
        "QueueDirectories": [tool.appendingPathComponent("requests").path],
        "ThrottleInterval": 1,
        "StandardOutPath": tool.appendingPathComponent("helper.log").path,
        "StandardErrorPath": tool.appendingPathComponent("helper-error.log").path,
    ]
    let newAgent = prepared.appendingPathComponent("helper.plist")
    try PropertyListSerialization.data(fromPropertyList: configuration, format: .xml, options: 0).write(to: newAgent)
    var replacements: [(URL, URL)] = [
        (runtime, tool.appendingPathComponent("runtime")),
        (picker, tool.appendingPathComponent("mac_picker/SubtitleFilePicker.app")),
    ]
    for file in files {
        replacements.append((prepared.appendingPathComponent(file),
                             (file.hasSuffix(".lua") ? scripts : tool).appendingPathComponent(file)))
    }
    replacements.append((newAgent, agent))
    let hadAgent = fm.fileExists(atPath: agent.path)
    var backups: [URL?] = []
    for (index, pair) in replacements.enumerated() {
        if fm.fileExists(atPath: pair.1.path) {
            let saved = stage.appendingPathComponent("backup-\(index)")
            try fm.copyItem(at: pair.1, to: saved)
            backups.append(saved)
        } else {
            backups.append(nil)
        }
    }
    // All payload checks and backups finish before the current installation is touched.
    _ = try serviceCommand(["/bin/launchctl", "bootout", domain, agent.path], true)
    var touched = 0
    do {
        for directory in ["requests", "responses", "archive", "failures"] {
            try fm.createDirectory(at: tool.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        for pair in replacements {
            try fm.createDirectory(at: pair.1.deletingLastPathComponent(), withIntermediateDirectories: true)
            touched += 1
            if fm.fileExists(atPath: pair.1.path) { try fm.removeItem(at: pair.1) }
            try fm.moveItem(at: pair.0, to: pair.1)
        }
        _ = try serviceCommand(["/bin/launchctl", "bootstrap", domain, agent.path], false)
    } catch {
        let originalError = error
        var restoreErrors: [String] = []
        _ = try? serviceCommand(["/bin/launchctl", "bootout", domain, agent.path], true)
        for index in (0..<touched).reversed() {
            let destination = replacements[index].1
            do {
                if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                if let saved = backups[index] { try fm.moveItem(at: saved, to: destination) }
            } catch {
                restoreErrors.append(error.localizedDescription)
            }
        }
        if hadAgent {
            do { _ = try serviceCommand(["/bin/launchctl", "bootstrap", domain, agent.path], false) }
            catch { restoreErrors.append(error.localizedDescription) }
        }
        if !restoreErrors.isEmpty {
            removeStage = false
            throw InstallError(message: "\(originalError.localizedDescription)\n恢复原安装时遇到问题，备份保留于：\(stage.path)")
        }
        throw originalError
    }
}

#if INSTALLER_TEST
let payload = URL(fileURLWithPath: CommandLine.arguments[1])
let home = URL(fileURLWithPath: CommandLine.arguments[2])
let fail = CommandLine.arguments.contains("--fail-bootstrap")
var bootstrapCalls = 0
do {
    try install(payload: payload, home: home, userID: 501) { command, _ in
        if command[1] == "bootstrap" {
            bootstrapCalls += 1
            if fail && bootstrapCalls == 1 { throw InstallError(message: "Simulated service failure") }
        }
        return ""
    }
    print("Install test passed")
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
#else
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
app.activate(ignoringOtherApps: true)
let prompt = NSAlert()
prompt.messageText = "达芬奇字幕工具"
prompt.informativeText = "安装到当前用户，包含字幕导出与翻译回填功能。"
prompt.addButton(withTitle: "安装")
prompt.addButton(withTitle: "取消")
if prompt.runModal() == .alertFirstButtonReturn {
    let result = NSAlert()
    do {
        guard let payload = Bundle.main.resourceURL?.appendingPathComponent("Payload") else {
            throw InstallError(message: "安装组件不完整，请重新解压安装包。")
        }
        try install(payload: payload, home: FileManager.default.homeDirectoryForCurrentUser, userID: getuid())
        result.messageText = "安装完成"
        result.informativeText = "请重新打开达芬奇，在“工作区 → 脚本”中使用字幕导出和替换。"
    } catch {
        result.alertStyle = .critical
        result.messageText = "安装失败"
        result.informativeText = error.localizedDescription
    }
    result.addButton(withTitle: "好")
    result.runModal()
}
#endif
