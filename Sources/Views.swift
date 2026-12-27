import SwiftUI
import ServiceManagement

func sizeText(_ bytes: Int) -> String {
    bytes < 1000 ? "\(bytes)바이트" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

// MARK: - 설정 창 (상단 아이콘 탭)

func makeSettingsWindow(settings: Settings, status: Status, log: LogStore, agent: SMAppService, openLog: @escaping () -> Void) -> NSWindow {
    let size = NSSize(width: 500, height: 520)
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    tabs.canPropagateSelectedChildViewControllerTitle = false
    func add(_ label: String, _ icon: String, _ view: some View) {
        let host = NSHostingController(rootView: view.formStyle(.grouped).frame(minWidth: 460, minHeight: 420))
        host.sizingOptions = []            // 탭을 바꿀 때 창 크기가 출렁이지 않게
        host.preferredContentSize = size
        let item = NSTabViewItem(viewController: host)
        item.label = label
        item.image = NSImage(systemSymbolName: icon, accessibilityDescription: label)
        tabs.addTabViewItem(item)
    }
    add("일반", "gearshape", GeneralTab(settings: settings, status: status, agent: agent))
    add("버튼별 기준", "computermouse", ButtonsTab(settings: settings))
    add("로그", "list.bullet.rectangle", LogTab(settings: settings, log: log, openLog: openLog))
    add("권한·시스템", "lock.shield", SystemTab(status: status))
    let w = NSWindow(contentViewController: tabs)
    w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    w.toolbarStyle = .preference
    w.title = "ClickNoDrag 설정"
    w.setContentSize(size)
    return w
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralTab: View {
    @ObservedObject var settings: Settings
    @ObservedObject var status: Status
    let agent: SMAppService
    @State private var registered = true

    private var launch: Binding<Bool> {
        Binding(get: { settings.launchAtLogin && registered }, set: { on in
            settings.launchAtLogin = on
            if on, agent.status != .enabled {
                try? agent.register()
                if agent.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
            registered = agent.status == .enabled
        })
    }
    private var version: String {
        func v(_ k: String) -> String { Bundle.main.object(forInfoDictionaryKey: k) as? String ?? "?" }
        return "버전 \(v("CFBundleShortVersionString")) (\(v("CFBundleVersion")))"
    }

    var body: some View {
        Form {
            Section("클릭 보정") {
                Toggle("클릭 보정 사용", isOn: $settings.enabled)
                if !status.active {
                    Label("손쉬운 사용 권한이 없어 보정이 동작하지 않습니다. 권한·시스템 탭에서 허용해 주세요.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                Note("누를 때 마우스가 살짝 밀려 드래그로 인식되는 것을 클릭으로 바로잡습니다.")
            }
            Section("오늘") {
                LabeledContent("보정한 클릭", value: "\(status.corrected)번")
                LabeledContent("기준을 넘은 짧은 이동", value: "\(status.missed)번")
                    .help("기준보다 많이 움직여 보정하지 않은 짧은 이동입니다. 클릭이 자주 여기에 잡히면 그 버튼의 기준을 올려 보세요.")
            }
            Section("앱") {
                Toggle("로그인 시 실행", isOn: launch)
                if settings.launchAtLogin && !registered {
                    Note("시스템 설정의 로그인 항목에서 ClickNoDrag가 꺼져 있어 로그인할 때 켜지지 않습니다. 위 스위치를 누르면 그 설정이 열립니다.")
                }
                Toggle("Dock에 아이콘 보이기", isOn: $settings.showInDock)
                    .help("끄면 메뉴 막대에만 나타납니다")
                Toggle("자동으로 업데이트 확인", isOn: $settings.autoCheckUpdates)
                    .help("하루 한 번 새 버전이 있는지 확인합니다")
                LabeledContent(version) {
                    HStack {
                        Link("GitHub", destination: Updater.repoURL)
                        Button("업데이트 확인") { Updater.checkNow() }
                    }
                }
            }
        }
        .onAppear { registered = agent.status == .enabled }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            registered = agent.status == .enabled
        }
    }
}

private struct ButtonsTab: View {
    @ObservedObject var settings: Settings
    var body: some View {
        Form {
            Section("보정 기준") {
                ForEach(Settings.buttonNames.indices, id: \.self) { slot in
                    Picker(Settings.buttonNames[slot], selection: $settings.thresholds[slot]) {
                        ForEach(Settings.thresholdChoices, id: \.self) { Text(Settings.thresholdName($0, slot: slot)).tag($0) }
                    }
                }
                .disabled(!settings.enabled)
                Note(settings.enabled ? "누른 채 이 거리보다 적게 움직이면 클릭으로 처리합니다. 높이면 짧은 드래그도 클릭이 될 수 있습니다."
                                      : "일반 탭에서 클릭 보정을 켜면 바꿀 수 있습니다.")
            }
            Section {
                HStack {
                    Spacer()
                    Button("기본값으로 되돌리기") { settings.thresholds = Settings.defaultThresholds }
                        .disabled(settings.thresholds == Settings.defaultThresholds)
                }
            }
        }
    }
}

private struct LogTab: View {
    @ObservedObject var settings: Settings
    let log: LogStore
    let openLog: () -> Void
    @State private var pendingDays: Int?
    @State private var confirmClear = false
    @State private var total = 0
    @State private var measured: Int?

    private var perDay: Int { measured ?? LogStore.assumedBytesPerDay }
    private func retentionLabel(_ days: Int) -> String {
        days == 0 ? "계속 보관 (1년마다 약 \(sizeText(perDay * 365)))"
                  : "\(Settings.retentionName(days)) (약 \(sizeText(perDay * days)))"
    }
    private var retention: Binding<Int> {
        Binding(get: { settings.retentionDays }, set: { days in
            if log.expired(keep: days).isEmpty { settings.retentionDays = days } else { pendingDays = days }
        })
    }

    var body: some View {
        Form {
            Section("기록") {
                Toggle("로그 기록", isOn: $settings.logging)
                LabeledContent("클릭 기록") { Button("로그 보기", action: openLog) }
                if let note = settings.notLoggedNote { Note(note) }
                Note("시각, 버튼, 이동 거리, 누른 시간만 저장합니다. 클릭 위치와 사용 중인 앱은 저장하지 않습니다.")
            }
            Section("보관") {
                Picker("보관 기간", selection: retention) {
                    ForEach(Settings.retentionChoices, id: \.self) { Text(retentionLabel($0)).tag($0) }
                }
                LabeledContent("현재 사용 중인 용량") {
                    HStack {
                        Text(sizeText(total))
                        Button("모두 지우기…", role: .destructive) { confirmClear = true }.disabled(total == 0)
                    }
                }
                Note(measured == nil ? "예상 용량은 하루 약 1,000번 클릭을 가정한 값입니다. 하루치 기록이 쌓이면 실제 사용량으로 계산합니다."
                                     : "예상 용량은 실제 기록의 하루 평균(\(sizeText(perDay)))으로 계산했습니다.")
            }
        }
        .onAppear(perform: reload)
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in reload() }
        .alert("오래된 로그를 지울까요?", isPresented: Binding(get: { pendingDays != nil }, set: { if !$0 { pendingDays = nil } }),
               presenting: pendingDays) { days in
            Button("지우고 변경", role: .destructive) { settings.retentionDays = days; reload() }
            Button("취소", role: .cancel) {}
        } message: { days in
            Text("보관 기간을 \(Settings.retentionName(days))로 줄이면 그보다 오래된 \(log.expired(keep: days).count)일치 로그가 지워집니다. 되돌릴 수 없습니다.")
        }
        .alert("로그를 모두 지울까요?", isPresented: $confirmClear) {
            Button("모두 지우기", role: .destructive) { log.removeAll(); reload() }
            Button("취소", role: .cancel) {}
        } message: { Text("저장된 클릭 로그가 모두 지워집니다. 되돌릴 수 없습니다.") }
    }

    private func reload() { total = log.totalSize; measured = log.measuredBytesPerDay() }
}

func openAccessibilitySettings() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
}

private struct SystemTab: View {
    @ObservedObject var status: Status
    var body: some View {
        Form {
            Section("권한") {
                LabeledContent {
                    Button("설정 열기", action: openAccessibilitySettings)
                } label: {
                    Label {
                        Text("손쉬운 사용: \(status.active ? "허용됨" : "필요함")")
                    } icon: {
                        Image(systemName: status.active ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(status.active ? .green : .orange)
                    }
                }
                Note("마우스 버튼 신호를 바로잡는 데 필요합니다. 허용하면 몇 초 안에 자동으로 시작합니다.")
            }
            Section("시스템") {
                LabeledContent("로그인 항목") { Button("설정 열기") { SMAppService.openSystemSettingsLoginItems() } }
                Note("비정상 종료 때 다시 켜지려면 로그인 항목에서 ClickNoDrag가 허용돼 있어야 합니다. 로그인할 때만 켜지지 않게 하려면 일반 탭의 ‘로그인 시 실행’을 끄세요.")
            }
        }
    }
}

// MARK: - 로그 창

extension ClickFilter.Kind {
    var label: String {
        switch self {
        case .click: "정상 클릭"; case .corrected: "보정됨"; case .missed: "기준 넘은 짧은 이동"; case .drag: "드래그"
        }
    }
    var symbol: String {
        switch self {
        case .click: "circle"; case .corrected: "checkmark.circle.fill"; case .missed: "exclamationmark.circle.fill"; case .drag: "arrow.right"
        }
    }
    var color: Color {
        switch self { case .corrected: .green; case .missed: .orange; default: .secondary }
    }
}

struct LogView: View {
    @ObservedObject var settings: Settings
    let log: LogStore
    @State private var days: [String] = []
    @State private var day = LogStore.day(Date())
    @State private var kind: ClickFilter.Kind?
    @State private var entries: [LogEntry] = []
    @State private var loaded = ""

    private var shown: [LogEntry] { kind.map { k in entries.filter { $0.kind == k } } ?? entries }
    private func count(_ k: ClickFilter.Kind) -> Int { entries.lazy.filter { $0.kind == k }.count }
    private func buttonName(_ b: Int64) -> String {
        b < 5 ? Settings.buttonNames[Settings.slot(b)] : "버튼 \(b + 1)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("날짜", selection: $day) { ForEach(days, id: \.self) { Text($0).tag($0) } }.fixedSize()
                Picker("종류", selection: $kind) {
                    Text("전체 \(entries.count)").tag(ClickFilter.Kind?.none)
                    ForEach(ClickFilter.Kind.allCases, id: \.self) { Text("\($0.label) \(count($0))").tag(Optional($0)) }
                }.fixedSize()
                Spacer()
                Button("Finder에서 보기") { NSWorkspace.shared.open(log.directory) }
                    .disabled(!FileManager.default.fileExists(atPath: log.directory.path))
            }
            .padding(12)
            if let note = settings.notLoggedNote {
                Label(note, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.bottom, 10)
            }
            Divider()
            Table(shown) {
                TableColumn("시각") { Text($0.time).monospacedDigit() }.width(min: 90, ideal: 100)
                TableColumn("버튼") { Text(buttonName($0.button)) }.width(min: 50, ideal: 60)
                TableColumn("결과") { e in
                    Label { Text(e.kind.label) } icon: { Image(systemName: e.kind.symbol).foregroundStyle(e.kind.color) }
                }.width(min: 140, ideal: 170)
                TableColumn("이동 거리") { Text(String(format: "%.1fpx", $0.distance)).monospacedDigit() }.width(min: 70, ideal: 80)
                TableColumn("누른 시간") { Text("\($0.milliseconds)ms").monospacedDigit() }.width(min: 70, ideal: 80)
            }
            .overlay {
                if shown.isEmpty {
                    ContentUnavailableView("기록이 없습니다", systemImage: "list.bullet.rectangle",
                                           description: Text("클릭하면 여기에 기록됩니다. 설정에서 로그 기록이 켜져 있는지 확인하세요."))
                }
            }
        }
        .frame(minWidth: 580, minHeight: 360)
        .onAppear(perform: reload)
        .onChange(of: day) { reload() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in reload() }
    }

    private func reload() {
        let today = LogStore.day(Date())
        var list = log.days()
        if !list.contains(today) { list.insert(today, at: 0) }
        if days != list { days = list }
        if !list.contains(day) { day = today }
        let key = "\(day):\(log.size(day: day))"     // 바뀐 게 있을 때만 다시 읽는다
        if key != loaded { entries = log.entries(day: day); loaded = key }
    }
}
