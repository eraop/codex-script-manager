import AppKit
import SwiftUI

struct ScriptManagerView: View {
    @ObservedObject var manager: ScriptManager
    let chooseFolder: () -> Void
    @State private var projectQuery = ""

    private var language: ScriptManagerLanguage { manager.language }

    private var filteredProjects: [ManagedProject] {
        let query = projectQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return manager.projects }
        return manager.projects.filter {
            $0.name.localizedStandardContains(query) || $0.directory.path.localizedStandardContains(query)
        }
    }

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
        let projects = filteredProjects
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("Projects", "项目")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(action: chooseFolder) { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help(language.openProjectTitle)
                    .accessibilityLabel(language.openProjectTitle)
            }
            .padding(.horizontal, 15)

            ManagerSearchField(placeholder: language.text("Find a project", "搜索项目"),
                               clearLabel: language.text("Clear project search", "清空项目搜索"), text: $projectQuery)
                .padding(.horizontal, 15)

            ScrollView {
                LazyVStack(spacing: 3) {
                    if projects.isEmpty && !manager.projects.isEmpty {
                        Text(language.text("No matching projects.", "没有符合条件的项目。"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                    }
                    ForEach(projects) { project in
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

private struct ManagerSearchField: View {
    let placeholder: String
    let clearLabel: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(clearLabel)
                .accessibilityLabel(clearLabel)
            }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isFocused ? Color.accentColor : Color(nsColor: .separatorColor))
                .allowsHitTesting(false)
        }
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
    @State private var packageFilter: PackageKey?

    private struct PackageKey: Hashable {
        let root: String
        let path: String
    }

    private struct PackageOption: Identifiable {
        let id: PackageKey
        let label: String
    }

    private var language: ScriptManagerLanguage { manager.language }

    private var selectedTask: ScriptTask? {
        project.tasks.first { $0.id == manager.selectedTaskIDs[project.id] }
    }

    private var query: String { manager.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ values: String...) -> Bool {
        query.isEmpty || values.contains { $0.localizedStandardContains(query) }
    }

    private var packageOptions: [PackageOption] {
        let roots = project.displayedRoots
        var options: [PackageKey: String] = [:]

        func add(_ path: String, name: String?, in root: ProjectRoot) {
            let key = PackageKey(root: root.id, path: path)
            guard options[key] == nil else { return }
            let folder = name ?? (path.isEmpty ? language.text("Root", "根目录") : (path as NSString).lastPathComponent)
            let label = path.isEmpty || folder == path ? folder : "\(folder) · \(path)"
            options[key] = roots.count > 1 ? "\(root.name) / \(label)" : label
        }

        for root in roots {
            for task in project.tasks where task.rootPath == root.id {
                add(task.packagePath, name: task.displayedPackageName, in: root)
            }
            for candidate in project.discoveries[root.id]?.candidates ?? [] {
                add(candidate.cwd, name: nil, in: root)
            }
        }
        return options.map { PackageOption(id: $0.key, label: $0.value) }.sorted { lhs, rhs in
            let comparison = lhs.label.localizedStandardCompare(rhs.label)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return (lhs.id.root, lhs.id.path) < (rhs.id.root, rhs.id.path)
        }
    }

    private func visibleTasks(in root: ProjectRoot, package: PackageKey?) -> [ScriptTask] {
        project.tasks.filter { task in
            task.rootPath == root.id && (!manager.activeOnly || manager.isRunning(task, in: project.id))
                && (package == nil || package == PackageKey(root: root.id, path: task.packagePath))
                && matches(root.id, root.name, task.name, task.command, task.detail, task.packagePath, task.displayedPackageName ?? "")
        }
    }

    private func visibleCandidates(in root: ProjectRoot, package: PackageKey?) -> [ProjectCommandTools.Candidate] {
        guard !manager.activeOnly else { return [] }
        return (project.discoveries[root.id]?.candidates ?? []).filter {
            (package == nil || package == PackageKey(root: root.id, path: $0.cwd))
                && matches(root.id, root.name, $0.name, $0.command, $0.cwd, $0.detail)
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
        let options = packageOptions
        let package = options.first { $0.id == packageFilter }?.id
        let processes = package == nil ? visibleExternalProcesses : []
        let grouped = project.displayedRoots.count > 1 || !processes.isEmpty || externalError != nil
        let filtering = manager.activeOnly || !query.isEmpty || package != nil
        let roots = project.displayedRoots.map { root in
            (root: root, tasks: visibleTasks(in: root, package: package), candidates: visibleCandidates(in: root, package: package))
        }.filter { !filtering || !$0.tasks.isEmpty || !$0.candidates.isEmpty }

        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                ManagerSearchField(placeholder: language.text("Search scripts", "搜索脚本"),
                                   clearLabel: language.text("Clear script search", "清空脚本搜索"), text: $manager.searchQuery)
                Picker(language.text("Package", "包"), selection: $packageFilter) {
                    Text(language.text("All packages", "全部包")).tag(PackageKey?.none)
                    ForEach(options) { Text($0.label).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 130)
                .disabled(options.isEmpty)
                Picker(language.text("Filter scripts by status", "按状态筛选脚本"), selection: $manager.activeOnly) {
                    Text(language.text("All", "全部")).tag(false)
                    Text(language.text("Active", "运行中")).tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .fixedSize()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .onChange(of: options.map(\.id)) { keys in
                if let packageFilter, !keys.contains(packageFilter) { self.packageFilter = nil }
            }

            ScriptColumns { EmptyView() } name: {
                Text(language.text("Script", "脚本"))
            } command: {
                Text(language.text("Command", "命令"))
            } status: {
                Text(language.text("Status", "状态"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 5)

            if roots.isEmpty, processes.isEmpty, externalError == nil {
                emptyTasks
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        if !processes.isEmpty || externalError != nil {
                            externalProcesses(processes)
                        }
                        ForEach(roots, id: \.root.id) { section in
                            let root = section.root
                            let expanded = expandedBinding(for: root)
                            if grouped {
                                groupHeading(root.name, path: root.id, count: section.tasks.count + section.candidates.count,
                                             expanded: expanded)
                            }
                            if !grouped || expanded.wrappedValue {
                                rootContents(root, rows: section.tasks, candidates: section.candidates)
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

    private func rootContents(_ root: ProjectRoot, rows: [ScriptTask], candidates: [ProjectCommandTools.Candidate]) -> some View {
        let discovery = project.discoveries[root.id]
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
                        selected: external.selectedID == nil && task.id == selectedTask?.id,
                        canStart: root.isAvailable && !task.isRetiredCommand) {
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
        VStack(alignment: .leading, spacing: 3) {
            groupHeading(language.text("External Processes", "外部运行"), count: items.count, expanded: $externalGroupExpanded)
            if externalGroupExpanded {
                if let externalError {
                    notice(externalError, icon: "exclamationmark.triangle")
                }
                ForEach(items) { item in
                    let process = item.process
                    let requested = external.requestedStopIDs.contains(item.id)
                    let status: TaskStatus = external.pendingStopID == item.id || requested ? .stopping : .running
                    let statusLabel = requested ? language.text("Stop requested", "已请求停止") : status.label(in: language)
                    ScriptListRow(name: process.name, detail: "PID \(process.pid)", command: process.directory,
                                  status: statusLabel, statusColor: status.color,
                                  selected: external.selectedID == item.id) {
                        external.select(item.id)
                    } control: {
                        if process.canStop {
                            ScriptActionButton(name: "\(process.name), PID \(process.pid)", title: language.text("Stop", "停止"),
                                               symbol: "stop.fill", disabled: external.pendingStopID != nil) {
                                external.select(item.id)
                                externalStopTarget = item
                                confirmingExternalStop = true
                            }
                        }
                    }
                }
            }
        }
    }

    private func groupHeading(_ name: String, path: String? = nil, count: Int, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold)).frame(width: 12)
                    .accessibilityHidden(true)
                Text(name).fontWeight(.semibold).lineLimit(1)
                if let path {
                    Text(path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(count.formatted()).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .frame(minHeight: 28)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(path ?? name)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(expanded.wrappedValue ? language.text("Expanded", "已展开") : language.text("Collapsed", "已折叠"))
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
        let location = candidate.cwd.isEmpty ? "." : candidate.cwd
        let workingDirectory = candidate.cwd.isEmpty ? root.id : root.directory.appendingPathComponent(candidate.cwd).path
        return ScriptColumns { EmptyView() } name: {
            ScriptName(name: candidate.name, detail: candidate.detail)
        } command: {
            VStack(alignment: .leading, spacing: 3) {
                ScriptCommand(text: candidate.command)
                Text(language.text("Run from \(location)", "工作目录 \(location)"))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).help(workingDirectory)
            }
        } status: {
            Button(language.text("Add", "添加")) {
                manager.saveCandidate(key) { error in
                    if let error { manager.errorMessage = error }
                }
            }
            .controlSize(.small)
            .disabled(!root.isAvailable || manager.savingCandidates.contains(key))
            .accessibilityLabel(language.text("Add \(candidate.name)", "添加 \(candidate.name)"))
        }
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
    let canStart: Bool
    let select: () -> Void
    let start: () -> Void
    let stop: () -> Void

    var body: some View {
        ScriptListRow(name: task.name, detail: task.displayedPackageName.map { "(\($0))" } ?? "", command: task.command,
                      status: run.status.label(in: language),
                      statusColor: run.status.color, selected: selected, select: select) {
            if run.status.isActive {
                ScriptActionButton(name: task.name, title: language.text("Stop", "停止"), symbol: "stop.fill",
                                   disabled: run.status == .stopping, action: stop)
            } else {
                ScriptActionButton(name: task.name, title: language.text("Run", "运行"), symbol: "play.fill",
                                   disabled: !canStart, action: start)
            }
        }
    }
}

private extension ScriptTask {
    var displayedPackageName: String? {
        guard !packagePath.isEmpty else { return nil }
        return packageName ?? (packagePath as NSString).lastPathComponent
    }
}

private struct ScriptActionButton: View {
    let name: String
    let title: String
    let symbol: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 13)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(disabled)
        .help(title)
        .accessibilityLabel("\(title) \(name)")
    }
}

private struct ScriptListRow<Control: View>: View {
    let name: String
    let detail: String
    let command: String
    let status: String
    let statusColor: Color
    let selected: Bool
    let select: () -> Void
    @ViewBuilder let control: () -> Control

    var body: some View {
        ScriptColumns(action: control) {
            Button(action: select) {
                ScriptName(name: name, detail: detail)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(detail.isEmpty ? name : "\(name) \(detail)")
            .accessibilityAddTraits(selected ? .isSelected : [])
        } command: {
            ScriptCommand(text: command)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: select)
        } status: {
            HStack(spacing: 5) {
                Circle().fill(statusColor).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(status).font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(statusColor)
            .help(status)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: select)
        }
        .frame(minHeight: 34)
        .background {
            if selected { RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.12)) }
        }
    }
}

private struct ScriptName: View {
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 4) {
            Text(name).font(.callout.weight(.semibold)).lineLimit(1).layoutPriority(1)
            if !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

private struct ScriptCommand: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(text)
    }
}

private struct ScriptColumns<Action: View, Name: View, Command: View, Status: View>: View {
    @ViewBuilder let action: () -> Action
    @ViewBuilder let name: () -> Name
    @ViewBuilder let command: () -> Command
    @ViewBuilder let status: () -> Status

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Color.clear.frame(height: 1)
                action()
            }
            .frame(width: 32)
            name().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            command().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            status().frame(width: 88, alignment: .leading)
        }
        .padding(.horizontal, 8)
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
