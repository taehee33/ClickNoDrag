import Cocoa
import ServiceManagement
import SwiftUI

let agentLabel = "com.hantaehee.clicknodrag.agent"
let agent = SMAppService.agent(plistName: agentLabel + ".plist")

// Finder 등에서 직접 열면 launchd 쪽에 넘기고 끝낸다. 그래야 비정상 종료 때 자동으로 다시 켜진다.
if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != agentLabel {
    if CommandLine.arguments.contains("--unregister") { try? agent.unregister(); exit(0) }
    // DMG 안에서 바로 열면 로그인 항목이 DMG 경로로 등록되므로 먼저 옮기게 한다.
    let path = Bundle.main.bundlePath
    if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "ClickNoDrag를 응용 프로그램 폴더로 옮겨 주세요"
        a.informativeText = "DMG 창에서 ClickNoDrag를 Applications 폴더로 끌어 놓은 뒤, 그 폴더에서 다시 열어 주세요."
        a.runModal()
        exit(0)
    }
    LoginLaunch.markManual(.standard)
    if agent.status != .enabled {
        do { try agent.register() } catch { NSLog("ClickNoDrag register: \(error)") }
    }
    if agent.status == .enabled {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["kickstart", "gui/\(getuid())/\(agentLabel)"]
        try? p.run(); p.waitUntilExit()
        if p.terminationStatus == 0 { exit(0) }
    }
    if agent.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    // 등록이 안 되면 자동 재실행 없이 이 프로세스로 동작한다.
}
let settings = Settings(defaults: .standard)
if !LoginLaunch.shouldRun(.standard, launchAtLogin: settings.launchAtLogin) { exit(0) }

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let defaults = UserDefaults.standard
    private let status = Status()
    private let log = LogStore(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ClickNoDrag/Logs"))
    private let tap = EventTap()
    private var item: NSStatusItem!
    private var timer: Timer?
    private var windows: [String: NSWindow] = [:]

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = makeMainMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = NSMenu()
        item.menu?.delegate = self
        tap.onResult = { [weak self] button, outcome in
            guard let self else { return }
            self.rollover()
            if outcome.kind == .corrected || outcome.kind == .missed {
                let key = outcome.kind.rawValue
                self.defaults.set(self.defaults.integer(forKey: key) + 1, forKey: key)
                self.loadCounts()
            }
            if settings.logging { self.log.append(button: button, outcome: outcome) }
        }
        settings.onChange = { [weak self] in self?.applySettings() }
        loadCounts()
        applySettings()
        if !AXIsProcessTrusted() {
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
        refresh()
        // 권한 변화와 잠자기 뒤 풀린 탭을 확인
        timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer!, forMode: .common)
        MainActor.assumeIsolated { Updater.startAutoCheck() }
    }

    // Dock 아이콘을 누르거나 앱을 다시 열면 설정 창을 보여 준다.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { openSettings() }
        return true
    }

    func applicationWillTerminate(_ n: Notification) {
        tap.stop(); defaults.set(false, forKey: "active")
    }

    private func applySettings() {
        tap.thresholds = settings.enabled ? settings.thresholds : []
        log.prune(keep: settings.retentionDays)
        DockIcon.apply(settings.showInDock ? .regular : .accessory, windows: Array(windows.values))
        updateIcon()
    }

    private func refresh() {
        rollover()
        let on: Bool
        if AXIsProcessTrusted() { on = tap.start() } else { tap.stop(); on = false }
        guard on != status.active else { return }
        status.active = on
        defaults.set(on, forKey: "active")
        updateIcon()
    }

    private func updateIcon() {
        let name = !status.active ? "exclamationmark.triangle" : (settings.enabled ? "cursorarrow.click" : "cursorarrow")
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "ClickNoDrag: \(statusText)")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "ClickNoDrag: \(statusText)"
    }

    private var statusText: String {
        !status.active ? "손쉬운 사용 권한 필요" : (settings.enabled ? "보정 중" : "꺼짐")
    }

    /// 날짜가 바뀌면 오늘 횟수를 0으로 하고 보관 기간이 지난 로그를 지운다.
    private func rollover() {
        let today = LogStore.day(Date())
        guard defaults.string(forKey: "day") != today else { return }
        defaults.set(today, forKey: "day")
        defaults.set(0, forKey: "corrected"); defaults.set(0, forKey: "missed")
        loadCounts()
        log.prune(keep: settings.retentionDays)
    }
    private func loadCounts() {
        status.corrected = defaults.integer(forKey: "corrected")
        status.missed = defaults.integer(forKey: "missed")
    }

    // MARK: 메뉴
    private func add(_ title: String, _ sel: Selector, to menu: NSMenu, key: String = "", on: Bool = false, tag: Int = 0) {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self; i.state = on ? .on : .off; i.tag = tag; menu.addItem(i)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rollover()
        menu.removeAllItems()
        func info(_ s: String) { let i = NSMenuItem(title: s, action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        info("ClickNoDrag \(version)")
        info("상태: \(statusText)")
        if !status.active { add("손쉬운 사용 설정 열기…", #selector(openPrivacy), to: menu) }
        info("오늘 보정한 클릭 \(status.corrected)번")
        info("기준을 넘은 짧은 이동 \(status.missed)번")
        menu.addItem(.separator())
        add("클릭 보정 사용", #selector(toggle), to: menu, on: settings.enabled)
        let sub = NSMenu()
        for (slot, name) in Settings.buttonNames.enumerated() {
            let choices = NSMenu()
            for px in Settings.thresholdChoices {
                add(Settings.thresholdName(px, slot: slot), #selector(pick(_:)), to: choices, on: settings.thresholds[slot] == px, tag: slot * 100 + px)
            }
            let px = settings.thresholds[slot]
            let row = NSMenuItem(title: "\(name): " + (px == 0 ? "보정 안 함 · 로그 안 남김" : "\(px)px"), action: nil, keyEquivalent: "")
            row.submenu = choices; sub.addItem(row)
        }
        let parent = NSMenuItem(title: "보정 기준", action: nil, keyEquivalent: "")
        parent.submenu = sub; menu.addItem(parent)
        menu.addItem(.separator())
        add("로그 보기…", #selector(openLog), to: menu)
        add("설정…", #selector(openSettings), to: menu, key: ",")
        add("업데이트 확인…", #selector(checkUpdates), to: menu)
        menu.addItem(.separator())
        add(LoginLaunch.quitTitle(launchAtLogin: settings.launchAtLogin, registered: agent.status == .enabled), #selector(quit), to: menu)
    }

    // Dock에 표시할 때 화면 위 메뉴 막대에 나오는 메뉴
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu(), window = NSMenu(title: "윈도우")
        add("설정…", #selector(openSettings), to: app, key: ",")
        add("로그 보기…", #selector(openLog), to: app, key: "l")
        add("업데이트 확인…", #selector(checkUpdates), to: app)
        app.addItem(.separator())
        add("ClickNoDrag 종료", #selector(quit), to: app, key: "q")
        window.addItem(NSMenuItem(title: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        for m in [app, window] { let i = NSMenuItem(); i.submenu = m; main.addItem(i) }
        return main
    }

    // MARK: 창
    private func show(_ key: String, _ make: () -> NSWindow) {
        if windows[key] == nil {
            let w = make()
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            windows[key] = w
        }
        NSApp.activate(ignoringOtherApps: true)
        windows[key]?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== w }   // 닫힌 창의 새로 고침 타이머까지 정리
    }

    @objc private func openSettings() {
        show("settings") {
            makeSettingsWindow(settings: settings, status: status, log: log, agent: agent) { [weak self] in self?.openLog() }
        }
    }
    @objc private func openLog() {
        show("log") {
            let w = NSWindow(contentViewController: NSHostingController(rootView: LogView(settings: settings, log: log)))
            w.title = "ClickNoDrag 로그"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 640, height: 480))
            return w
        }
    }
    @objc private func checkUpdates() { MainActor.assumeIsolated { Updater.checkNow() } }
    @objc private func toggle() { settings.enabled.toggle() }
    @objc private func pick(_ s: NSMenuItem) { settings.thresholds[s.tag / 100] = s.tag % 100 }
    @objc private func openPrivacy() {
        openAccessibilitySettings()
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
