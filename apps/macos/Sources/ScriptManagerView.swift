import AppKit
import SwiftUI

struct ScriptManagerView: View {
    @ObservedObject var manager: ScriptManager
    let chooseFolder: () -> Void

    private var language: ScriptManagerLanguage { manager.language }

    var body: some View {
        HSplitView {
            sidebar.frame(minWidth: 175, idealWidth: 212, maxWidth: 240)
            if let project = manager.selectedProject {
                ProjectView(manager: manager, project: project)
                    .id(project.id)
                    .frame(minWidth: 485, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(language.openProjectTitle)
                        .font(.title2.weight(.semibold))
                    Text(language.text("Choose a local project folder to see its scripts.", "选择本地项目目录，查看可运行的脚本。"))
                        .foregroundStyle(.secondary)
                    Button(language.text("Choose Folder…", "选择目录…"), action: chooseFolder)
                }
                .frame(minWidth: 485, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .alert(language.text("Could Not Open Project", "无法打开项目"), isPresented: Binding(
            get: { manager.errorMessage != nil },
            set: { if !$0 { manager.errorMessage = nil } }
        )) {
            Button(language.text("OK", "好"), role: .cancel) { manager.errorMessage = nil }
        } message: {
            Text(manager.errorMessage ?? "")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("Projects", "项目")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(action: chooseFolder) { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help(language.openProjectTitle)
                    .accessibilityLabel(language.openProjectTitle)
            }
            .padding(.horizontal, 15)

            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(manager.projects) { project in
                        Button { manager.selectProject(project.id) } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "folder")
                                    .foregroundStyle(.secondary)
                                Text(project.name).lineLimit(1)
                                Spacer(minLength: 3)
                                if let count = manager.activeCount[project.id] {
                                    ActiveBadge(count: count, language: language)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                            .background {
                                if manager.selectedProjectID == project.id {
                                    RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.14))
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(project.directory.path)
                        .accessibilityAddTraits(manager.selectedProjectID == project.id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 7)
            }
        }
        .padding(.top, 15)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

private struct ActiveBadge: View {
    let count: Int
    let language: ScriptManagerLanguage

    private var runningTasks: String {
        let english = count == 1 ? "1 running task" : "\(count) running tasks"
        return language.text(english, "\(count) 个任务正在运行")
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.green).frame(width: 5, height: 5)
            Text(language.text("Active", "运行中")).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.green.opacity(0.14), in: Capsule())
        .help(runningTasks)
        .accessibilityLabel(runningTasks)
    }
}

@MainActor
private struct ProjectView: View {
    @ObservedObject var manager: ScriptManager
    let project: ManagedProject
    @StateObject private var external = ExternalProcessList()
    @State private var windowIsVisible = false
    @State private var rescanID = UUID()
    @State private var externalGroupExpanded = true
    @State private var confirmingExternalStop = false
    @State private var externalStopTarget: ExternalProcessService.Item?

    private var language: ScriptManagerLanguage { manager.language }

    private var selectedTask: ScriptTask? {
        project.tasks.first { $0.id == manager.selectedTaskIDs[project.id] }
    }

    private var query: String { manager.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ values: String...) -> Bool {
        query.isEmpty || values.contains { $0.localizedStandardContains(query) }
    }

    private func visibleTasks(in root: ProjectRoot) -> [ScriptTask] {
        project.tasks.filter { task in
            task.rootPath == root.id && (!manager.activeOnly || manager.isRunning(task, in: project.id))
                && matches(root.id, root.name, task.name, task.command, task.detail)
        }
    }

    private func visibleCandidates(in root: ProjectRoot) -> [ProjectCommandTools.Candidate] {
        guard !manager.activeOnly else { return [] }
        return (project.discoveries[root.id]?.candidates ?? []).filter {
            matches(root.id, root.name, $0.name, $0.command, $0.cwd, $0.detail)
        }
    }

    private var visibleRoots: [ProjectRoot] {
        project.displayedRoots.filter {
            (!manager.activeOnly && query.isEmpty) || !visibleTasks(in: $0).isEmpty || !visibleCandidates(in: $0).isEmpty
        }
    }

    private var visibleExternalProcesses: [ExternalProcessService.Item] {
        guard project.isAvailable else { return [] }
        return external.items.filter { matches($0.process.name, String($0.process.pid), $0.process.directory) }
    }

    private var externalError: String? { project.isAvailable ? external.stopError ?? external.listError : nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VSplitView {
                tasks.frame(minHeight: 155, idealHeight: 300, maxHeight: .infinity)
                if project.isAvailable, let item = external.selected {
                    ExternalProcessLogView(processes: external, item: item, language: language)
                        .frame(minHeight: 150, idealHeight: 215, maxHeight: .infinity)
                } else if let task = selectedTask {
                    let run = manager.run(for: task, in: project)
                    TaskLogView(task: task, language: language, run: run) { manager.stop(run) }
                        .frame(minHeight: 150, idealHeight: 215, maxHeight: .infinity)
                }
            }
        }
        .background {
            WindowVisibilityObserver(isVisible: $windowIsVisible).frame(width: 0, height: 0)
        }
        .task(id: windowIsVisible && project.isAvailable ? rescanID : nil) {
            guard windowIsVisible, project.isAvailable else { return }
            await external.monitor(manager, projectID: project.id)
        }
        .task(id: windowIsVisible && project.isAvailable ? external.logSelection : nil) {
            if windowIsVisible, project.isAvailable, let selection = external.logSelection {
                await external.followLog(selection, manager: manager, projectID: project.id)
            }
        }
        .alert(language.text("Stop External Process?", "停止外部进程？"),
               isPresented: $confirmingExternalStop, presenting: externalStopTarget) { item in
            Button(language.text("Stop", "停止"), role: .destructive) {
                Task { await external.stop(item, manager: manager, projectID: project.id) }
            }
            Button(language.text("Cancel", "取消"), role: .cancel) {}
        } message: { item in
            Text("\(item.process.name) · PID \(item.process.pid)\n\(item.process.directory)")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(.title3.weight(.semibold)).lineLimit(1)
                Text(project.directory.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(project.directory.path)
            }
            Spacer(minLength: 8)
            if project.isScanning {
                ProgressView().controlSize(.small).accessibilityLabel(language.text("Scanning scripts", "正在扫描脚本"))
            }
            Button {
                manager.synchronizeProjects(force: true)
                manager.refresh(project.id)
                rescanID = UUID()
            } label: {
                Label(language.text("Rescan", "重新扫描"), systemImage: "arrow.clockwise")
            }
            .disabled(project.isScanning)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private var tasks: some View {
        let processes = visibleExternalProcesses
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                Text(language.text("Scripts", "脚本")).font(.subheadline.weight(.semibold))
                Text(project.tasks.count.formatted())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Toggle(language.text("Active", "运行中"), isOn: $manager.activeOnly)
                    .toggleStyle(.button)
                    .controlSize(.small)
                TextField(language.text("Filter scripts", "筛选脚本"), text: $manager.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)

            if visibleRoots.isEmpty, processes.isEmpty, externalError == nil {
                emptyTasks
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        if !processes.isEmpty || externalError != nil {
                            externalProcesses(processes)
                        }
                        ForEach(visibleRoots) { root in
                            if project.displayedRoots.count > 1 {
                                DisclosureGroup(isExpanded: expandedBinding(for: root)) {
                                    rootContents(root)
                                } label: {
                                    HStack(spacing: 7) {
                                        Text(root.name).font(.callout.weight(.semibold))
                                        Text(root.id).font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                    .help(root.id)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                            } else {
                                rootContents(root)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                }
                .accessibilityLabel(language.text("Project scripts", "项目脚本"))
            }
        }
    }

    private func expandedBinding(for root: ProjectRoot) -> Binding<Bool> {
        Binding(
            get: { manager.isRootExpanded(root.id, in: project.id) },
            set: { manager.setRootExpanded($0, rootPath: root.id, in: project.id) }
        )
    }

    private func rootContents(_ root: ProjectRoot) -> some View {
        let discovery = project.discoveries[root.id]
        let rows = visibleTasks(in: root)
        let candidates = visibleCandidates(in: root)
        return VStack(alignment: .leading, spacing: 3) {
            if !root.isAvailable {
                notice(language.text("Project folder unavailable", "项目目录不可用"), icon: "exclamationmark.triangle")
            }
            if let error = discovery?.commandConfigError {
                notice(error.message(in: language), icon: "exclamationmark.triangle")
            }
            if let error = discovery?.actionError {
                notice(error.localized(in: language), icon: "exclamationmark.triangle")
            }
            ForEach(rows) { task in
                let run = manager.run(for: task, in: project)
                TaskRow(task: task, language: language, run: run,
                        selected: external.selectedID == nil && task.id == selectedTask?.id) {
                    external.select(nil)
                    manager.selectTask(task.id, in: project)
                } start: {
                    external.select(nil)
                    manager.start(task, in: project)
                } stop: {
                    external.select(nil)
                    manager.selectTask(task.id, in: project)
                    manager.stop(run)
                }
            }
            if !candidates.isEmpty {
                Text(language.text("Suggested commands", "建议命令"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 5)
            }
            ForEach(candidates) { candidate in
                candidateRow(candidate, in: root)
            }
            if root.isAvailable, rows.isEmpty, candidates.isEmpty {
                notice(project.isScanning ? language.text("Scanning scripts…", "正在扫描脚本…")
                    : language.text("No runnable scripts found", "未发现可运行脚本"))
            }
        }
    }

    private func externalProcesses(_ items: [ExternalProcessService.Item]) -> some View {
        DisclosureGroup(isExpanded: $externalGroupExpanded) {
            VStack(alignment: .leading, spacing: 3) {
                if let externalError {
                    notice(externalError, icon: "exclamationmark.triangle")
                }
                ForEach(items) { item in
                    let process = item.process
                    let requested = external.requestedStopIDs.contains(item.id)
                    let status: TaskStatus = external.pendingStopID == item.id || requested ? .stopping : .running
                    let statusLabel = requested ? language.text("Stop requested", "已请求停止") : status.label(in: language)
                    ScriptListRow(name: process.name, detail: "PID \(process.pid) · \(process.directory)",
                                  hint: process.directory, status: statusLabel, statusColor: status.color,
                                  selected: external.selectedID == item.id) {
                        external.select(item.id)
                    } control: {
                        ScriptStopButton(name: "\(process.name), PID \(process.pid)", language: language,
                                         disabled: !process.canStop || external.pendingStopID != nil) {
                            external.select(item.id)
                            externalStopTarget = item
                            confirmingExternalStop = true
                        }
                    }
                }
            }
        } label: {
            Text(language.text("External Processes", "外部运行"))
                .font(.callout.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func notice(_ text: String, icon: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func candidateRow(_ candidate: ProjectCommandTools.Candidate, in root: ProjectRoot) -> some View {
        let key = ScriptManager.CandidateKey(projectID: project.id, rootPath: root.id, candidateID: candidate.id)
        let workingDirectory = candidate.cwd.isEmpty ? root.id : root.directory.appendingPathComponent(candidate.cwd).path
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.name).font(.callout.weight(.semibold))
                Text(candidate.command).font(.system(.caption, design: .monospaced)).lineLimit(1)
                Text(workingDirectory).font(.caption).lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(.secondary)
            .help("\(candidate.command)\n\(workingDirectory)")
            Spacer(minLength: 5)
            Button {
                manager.saveCandidate(key) { error in
                    if let error { manager.errorMessage = error }
                }
            } label: {
                Label(language.text("Add", "添加"), systemImage: "plus")
            }
            .controlSize(.small)
            .disabled(manager.savingCandidates.contains(key))
            .accessibilityLabel(language.text("Add \(candidate.name)", "添加 \(candidate.name)"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    private var emptyTasks: some View {
        Text(language.text("No matching scripts", "没有匹配的脚本"))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TaskRow: View {
    let task: ScriptTask
    let language: ScriptManagerLanguage
    @ObservedObject var run: TaskRun
    let selected: Bool
    let select: () -> Void
    let start: () -> Void
    let stop: () -> Void

    var body: some View {
        ScriptListRow(name: task.name, detail: task.detail, hint: task.command, status: run.status.label(in: language),
                      statusColor: run.status.color, selected: selected, select: select) {
            if run.status.isActive {
                ScriptStopButton(name: task.name, language: language, disabled: run.status == .stopping, action: stop)
            } else {
                Button(action: start) { Label(language.text("Start", "启动"), systemImage: "play.fill") }
                    .accessibilityLabel(language.text("Start \(task.name)", "启动 \(task.name)"))
            }
        }
    }
}

private struct ScriptStopButton: View {
    let name: String
    let language: ScriptManagerLanguage
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(language.text("Stop", "停止"), systemImage: "stop.fill") }
            .disabled(disabled)
            .accessibilityLabel(language.text("Stop \(name)", "停止 \(name)"))
    }
}

private struct ScriptListRow<Control: View>: View {
    let name: String
    let detail: String
    let hint: String
    let status: String
    let statusColor: Color
    let selected: Bool
    let select: () -> Void
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 12) {
            Button(action: select) {
                HStack(spacing: 9) {
                    Image(systemName: "terminal")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.callout.weight(.semibold)).lineLimit(1)
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(hint)
            .accessibilityAddTraits(selected ? .isSelected : [])

            Text(status)
                .font(.caption.monospacedDigit())
                .foregroundStyle(statusColor)
                .fixedSize()

            control()
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .background {
            if selected { RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.12)) }
        }
    }
}

private struct WindowVisibilityObserver: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> Observer {
        Observer()
    }

    func updateNSView(_ view: Observer, context: Context) {
        view.onChange = { visible in
            if isVisible != visible { isVisible = visible }
        }
        view.checkVisibility()
    }

    final class Observer: NSView {
        var onChange: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(windowOcclusionChanged(_:)),
                                                       name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            checkVisibility()
        }

        @objc private func windowOcclusionChanged(_ notification: Notification) { checkVisibility() }

        func checkVisibility() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onChange?(self.window?.isVisible == true && self.window?.occlusionState.contains(.visible) == true)
            }
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

private struct TaskLogView: View {
    let task: ScriptTask
    let language: ScriptManagerLanguage
    @ObservedObject var run: TaskRun
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text(language.text("Logs", "日志")).font(.subheadline.weight(.semibold))
                Text(task.command)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(task.command)
                Spacer(minLength: 5)
                if run.status.isActive {
                    Button(action: stop) { Label(language.text("Stop", "停止"), systemImage: "stop.fill") }
                        .controlSize(.small)
                        .disabled(run.status == .stopping)
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(run.log, forType: .string)
                } label: {
                    Label(language.text("Copy Logs", "复制日志"), systemImage: "document.on.document")
                }
                .controlSize(.small)
                .disabled(run.log.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            Divider()
            if run.log.isEmpty {
                Text(language.text("Output appears here once you start the script.", "启动脚本后，输出会显示在这里。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                LogTextView(log: run.log, language: language).id(task.id)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct LogTextView: NSViewRepresentable {
    let log: String
    let language: ScriptManagerLanguage
    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isSelectable = true
            text.font = Self.font
            text.textContainerInset = NSSize(width: 13, height: 10)
        }
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, let storage = text.textStorage else { return }
        text.setAccessibilityLabel(language.text("Script output", "脚本输出"))
        guard text.string != log else { return }
        let oldLog = text.string
        let wasAtEnd = oldLog.isEmpty || scroll.documentVisibleRect.maxY >= text.bounds.maxY - 10
        let selection = text.selectedRange()
        let updatedLog = log as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: NSColor.textColor]
        if updatedLog.hasPrefix(oldLog) {
            let appended = NSAttributedString(string: updatedLog.substring(from: storage.length), attributes: attributes)
            storage.replaceCharacters(in: NSRange(location: storage.length, length: 0),
                                      with: appended)
            text.setSelectedRange(selection)
        } else {
            storage.setAttributedString(NSAttributedString(string: log, attributes: attributes))
        }
        if wasAtEnd, selection.length == 0 {
            text.scrollRangeToVisible(NSRange(location: updatedLog.length, length: 0))
            if oldLog.isEmpty {
                DispatchQueue.main.async { [weak text] in text?.scrollToEndOfDocument(nil) }
            }
        }
    }
}
