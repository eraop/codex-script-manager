import AppKit
import SwiftUI

@MainActor
final class ExternalProcessList: ObservableObject {
    @Published private(set) var items: [ExternalProcessService.Item] = []
    @Published private(set) var selectedID: String?
    @Published var selectedStreamID: String?
    @Published private(set) var listError: String?
    @Published private(set) var stopError: String?
    @Published private(set) var pendingStopID: String?
    @Published private(set) var requestedStopIDs: Set<String> = []
    @Published private var output: LogOutput?

    struct LogSelection: Hashable {
        let processID: String
        let stream: String
    }

    private struct LogOutput {
        let selection: LogSelection
        let result: Result<String, Error>
    }

    var selected: ExternalProcessService.Item? { items.first { $0.id == selectedID } }

    var stream: ExternalProcessLogs.Source? {
        selected?.streams.first { $0.id == selectedStreamID } ?? selected?.streams.first
    }

    var logSelection: LogSelection? {
        guard let selected, let stream else { return nil }
        return LogSelection(processID: selected.id, stream: stream.id)
    }

    var log: String? {
        guard output?.selection == logSelection, case .success(let text) = output?.result else { return nil }
        return text
    }

    func logStatus(in language: ScriptManagerLanguage) -> String {
        guard let logSelection else {
            return language.text("No readable log file. Terminal output is available in the original terminal.",
                                 "未找到可读取的日志文件。终端输出可在原终端查看。")
        }
        guard let output, output.selection == logSelection else { return language.text("Reading log…", "正在读取日志…") }
        if case .failure(let error) = output.result { return ExternalProcessService.message(error, in: language) }
        return language.text("The log is empty.", "日志为空。")
    }

    func select(_ id: String?) {
        guard selectedID != id else { return }
        selectedID = id
        selectedStreamID = nil
        output = nil
        stopError = nil
    }

    func monitor(_ manager: ScriptManager, projectID: String) async {
        while !Task.isCancelled {
            do {
                let next = try await inspect(manager, projectID: projectID, operation: ExternalProcessService.list)
                guard !Task.isCancelled else { return }
                items = next
                if selected == nil { select(nil) }
                requestedStopIDs.formIntersection(next.map(\.id))
                listError = nil
            } catch {
                guard !Task.isCancelled else { return }
                items = []
                select(nil)
                listError = ExternalProcessService.message(error, in: manager.language)
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func followLog(_ selection: LogSelection, manager: ScriptManager, projectID: String) async {
        while !Task.isCancelled {
            let result: Result<String, Error>
            do {
                let text = try await inspect(manager, projectID: projectID) {
                    try ExternalProcessService.log(selection.processID, stream: selection.stream, in: $0)
                }
                result = .success(text)
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            output = LogOutput(selection: selection, result: result)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func stop(_ item: ExternalProcessService.Item, manager: ScriptManager, projectID: String) async {
        guard pendingStopID == nil else { return }
        pendingStopID = item.id
        stopError = nil
        defer { pendingStopID = nil }
        do {
            try await inspect(manager, projectID: projectID) { try ExternalProcesses.stop(item.id, in: $0) }
            requestedStopIDs.insert(item.id)
        } catch {
            stopError = ExternalProcessService.message(error, in: manager.language)
        }
    }

    private func inspect<Value>(_ manager: ScriptManager, projectID: String,
                                operation: @escaping (ExternalProcesses.Scope) throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            manager.inspectExternalProcesses(in: projectID, operation: operation) { continuation.resume(with: $0) }
        }
    }
}

struct ExternalProcessLogView: View {
    @ObservedObject var processes: ExternalProcessList
    let item: ExternalProcessService.Item
    let language: ScriptManagerLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text(language.text("Logs", "日志")).font(.subheadline.weight(.semibold))
                Text("\(item.process.name) · PID \(item.process.pid)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.process.directory)
                Spacer(minLength: 5)
                if let stream = processes.stream {
                    Picker(language.text("Log File", "日志文件"), selection: Binding(
                        get: { stream.id }, set: { processes.selectedStreamID = $0 }
                    )) {
                        ForEach(item.streams, id: \.id) { Text($0.label).tag($0.id) }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
                let closeLabel = language.text("Close Log", "关闭日志")
                Button {
                    processes.select(nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(closeLabel)
                .accessibilityLabel(closeLabel)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            Divider()
            if let log = processes.log, !log.isEmpty {
                LogTextView(log: log, language: language).id(processes.logSelection)
            } else {
                Text(processes.logStatus(in: language))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
