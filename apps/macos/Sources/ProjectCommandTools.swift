import Foundation

enum ProjectCommandTools {
    struct Message: Error, Decodable {
        let english: String
        let chinese: String

        func localized(in language: ScriptManagerLanguage) -> String { language.text(english, chinese) }
    }

    struct Candidate: Decodable, Identifiable {
        let id: String
        let name: String
        let command: String
        let cwd: String
        let detail: String

        func row(rootPath: String) -> [String: String] {
            ["id": id, "name": name, "command": command, "cwd": cwd, "detail": detail, "rootPath": rootPath]
        }
    }

    struct Action: Decodable {
        let id: String
        let name: String
        let command: String
        let cwd: String
        let detail: String
        let shell: String
    }

    struct Scan: Decodable {
        let candidates: [Candidate]
        let actions: [Action]
        let actionError: Message?
    }

    private struct Save: Decodable {
        let ok: Bool?
        let error: Message?
    }

    private static let helperPaths: (resource: URL?, package: URL) = {
        let bundle = Bundle.main
        return (bundle.url(forResource: "project_commands", withExtension: "py"),
                bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent())
    }()

    static func prepare() { _ = helperPaths }

    private enum InvocationFailure: Error {
        case missingHelper, missingPython, unsuccessful

        var message: Message {
            switch self {
            case .missingHelper:
                return Message(english: "The project command scanner is missing. Quit and reopen Script Manager after running scripts finish.",
                               chinese: "项目命令扫描器文件已缺失。请等脚本结束后退出并重新打开脚本管理。")
            case .missingPython:
                return Message(english: "Could not find Python 3 to run the project command scanner.",
                               chinese: "找不到用于运行项目命令扫描器的 Python 3。")
            case .unsuccessful:
                return Message(english: "Could not load project command suggestions. Rescan the project to try again.",
                               chinese: "无法加载项目命令建议。请重新扫描此项目后重试。")
            }
        }
    }

    static func scan(in root: URL) -> Scan {
        do {
            return try invoke(Scan.self, arguments: ["scan", root.path])
        } catch let error as InvocationFailure {
            return Scan(candidates: [], actions: [], actionError: error.message)
        } catch {
            return Scan(candidates: [], actions: [], actionError: InvocationFailure.unsuccessful.message)
        }
    }

    static func save(_ candidateID: String, in root: URL) -> Result<Void, Message> {
        do {
            let response = try invoke(Save.self, arguments: ["add", root.path, candidateID])
            if response.ok == true { return .success(()) }
            if let error = response.error { return .failure(error) }
        } catch let error as InvocationFailure where error != .unsuccessful {
            return .failure(error.message)
        } catch {}
        return .failure(Message(english: "Could not save the suggested command.", chinese: "无法保存建议的命令。"))
    }

    private static func helperURL() throws -> URL {
        let fileManager = FileManager.default
        if let resource = helperPaths.resource, fileManager.isReadableFile(atPath: resource.path) { return resource }
        let package = helperPaths.package
        let installed = package.appendingPathComponent("project_commands.py")
        if fileManager.isReadableFile(atPath: installed.path) { return installed }

        // Codex can remove the running app's package when it installs a newer version.
        let plugin = package.deletingLastPathComponent()
        let cache = plugin.deletingLastPathComponent().deletingLastPathComponent()
        guard plugin.lastPathComponent == "script-manager", cache.lastPathComponent == "cache",
              cache.deletingLastPathComponent().lastPathComponent == "plugins" else {
            throw InvocationFailure.missingHelper
        }
        let versions = (try? fileManager.contentsOfDirectory(at: plugin, includingPropertiesForKeys: nil)) ?? []
        let ordered = versions.filter { url in
            let parts = url.lastPathComponent.split(separator: ".", omittingEmptySubsequences: false)
            return parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }
        }.sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
        for version in ordered {
            let helper = version.appendingPathComponent("project_commands.py")
            if fileManager.isReadableFile(atPath: helper.path) { return helper }
        }
        throw InvocationFailure.missingHelper
    }

    private static func invoke<Response: Decodable>(_ type: Response.Type, arguments: [String]) throws -> Response {
        let script = try helperURL()
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", script.path] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationReason == .exit && process.terminationStatus == 127 { throw InvocationFailure.missingPython }
        guard process.terminationReason == .exit && process.terminationStatus == 0 else {
            throw InvocationFailure.unsuccessful
        }
        return try JSONDecoder().decode(type, from: data)
    }
}
