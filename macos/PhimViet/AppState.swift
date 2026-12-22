import Carbon
import Cocoa

/// Bản địa hoá: khoá là chuỗi tiếng Việt (ngôn ngữ phát triển), `en.lproj` dịch sang tiếng Anh.
func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

/// Trạng thái dùng chung của tiến trình input method.
final class AppState {
    static let shared = AppState()
    /// Cài đặt thay đổi (trong tiến trình).
    static let didChange = Notification.Name("PhimViet.preferencesDidChange")

    let store = PreferencesStore(defaults: .standard)
    private(set) var prefs: Preferences
    let trust = ClientTrust()
    let clicks = ClickMonitor()
    let statusItem = StatusItemController()
    private(set) var activeVietnamese = true
    weak var activeController: PhimVietInputController?

    private init() {
        prefs = store.load()
    }

    func start() {
        clicks.start()
        activeVietnamese = store.defaultVietnamese
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(externalChange),
            name: PreferencesStore.changedNotification, object: nil,
            suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(inputSourceChanged),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            suspensionBehavior: .deliverImmediately)
        syncSource()
        scheduleSecureCheck()
        Log.app.info("started, engine \(RustEngine.version, privacy: .public)")
    }

    @objc private func inputSourceChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            Log.app.notice("source \(Self.currentSource().rawValue, privacy: .public) locked=\(IsSecureEventInputEnabled())")
            self.syncSource()
        }
    }

    /// Nhớ Phím Việt có đang được dùng trước khi bị Secure Input khoá — để cảnh báo đúng và chọn lại sau khi hết khoá.
    private var restorer = SourceRestorer()
    private var secure = SecureInputState.off
    private var secureTimer: Timer?
    /// Chờ macOS tự trả lại nguồn nhập (đo thực tế < 0,3 giây) trước khi tự chọn lại.
    private static let restoreDelay: TimeInterval = 0.6

    /// Kiểm thưa khi bình thường, dày khi đang bị khoá để phản ứng nhanh lúc rời ô mật khẩu.
    private func scheduleSecureCheck() {
        secureTimer = Timer.scheduledTimer(withTimeInterval: secure.enabled ? 0.5 : 2, repeats: false) { [weak self] _ in
            self?.syncSource()
            self?.scheduleSecureCheck()
        }
    }

    /// Đọc Secure Input và nguồn nhập CÙNG lúc: thông báo chuyển sang ABC có thể tới trước lần kiểm định kỳ,
    /// dùng trạng thái khoá cũ sẽ tưởng nhầm là người dùng tự bỏ Phím Việt.
    private func syncSource() {
        let s = SecureInput.current { NSRunningApplication(processIdentifier: $0)?.localizedName }
        if s != secure {
            secure = s
            Log.app.notice("secure input \(s.enabled ? "on" : "off", privacy: .public) \(s.ownerName ?? "-", privacy: .public)")
        }
        if restorer.observe(locked: s.enabled, source: Self.currentSource()) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreDelay) { [weak self] in self?.restoreSource() }
        }
        refreshStatusItem()
    }

    private func restoreSource() {
        guard restorer.resolve(locked: IsSecureEventInputEnabled(), source: Self.currentSource()) else { return }
        let status = Self.selectOurSource()
        Log.app.notice("restore source after secure input status=\(status)")
    }

    /// Biểu tượng V/E chỉ hiện khi Phím Việt (input method) đang được chọn — chọn ABC (dùng Phím Việt Key)
    /// thì ẩn, để thanh menu không có hai chữ V.
    private func refreshStatusItem() {
        let warn = secure.enabled && restorer.prefersUs
        statusItem.warning = warn ? secure : .off
        // Đang bị khoá: luôn hiện cảnh báo, kể cả khi người dùng tắt biểu tượng V/E.
        statusItem.setVisible((prefs.showStatusItem && Self.currentSource() == .ours) || warn)
    }

    private static let bundleID = Bundle.main.bundleIdentifier ?? "com.phimviet.inputmethod.PhimViet"

    private static func currentSource() -> SourceKind {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = TISGetInputSourceProperty(src, kTISPropertyInputSourceID),
              let type = TISGetInputSourceProperty(src, kTISPropertyInputSourceType)
        else { return .ours }
        if (Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String).hasPrefix(bundleID) { return .ours }
        return CFEqual(Unmanaged<CFString>.fromOpaque(type).takeUnretainedValue(), kTISTypeKeyboardLayout)
            ? .layout : .other
    }

    private static func selectOurSource() -> OSStatus {
        let filter = [kTISPropertyInputSourceID as String: bundleID + ".vi"] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
              let src = list.first
        else { return OSStatus(paramErr) }
        return TISSelectInputSource(src)
    }

    @objc private func externalChange(_ n: Notification) {
        // Không phản ứng với thông báo do chính tiến trình này phát.
        if (n.userInfo?["sender"] as? String) == "ime" { return }
        reload()
    }

    func reload() {
        let old = prefs
        prefs = store.load()
        if prefs.directTyping && !old.directTyping { trust.reset() }
        refreshStatusItem()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        Log.app.info("preferences reloaded")
    }

    /// Đổi cài đặt từ menu nhập liệu.
    func update(_ change: (inout Preferences) -> Void) {
        let old = prefs
        change(&prefs)
        guard prefs != old else { return }
        if prefs.directTyping && !old.directTyping { trust.reset() }
        store.save(prefs)
        refreshStatusItem()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        DistributedNotificationCenter.default().postNotificationName(
            PreferencesStore.changedNotification, object: nil,
            userInfo: ["sender": "ime"], deliverImmediately: true)
    }

    func modeChanged(vietnamese: Bool, controller: PhimVietInputController) {
        activeController = controller
        activeVietnamese = vietnamese
        statusItem.update(vietnamese: vietnamese)
    }

    /// Từ thanh menu: đổi chế độ cho app đang dùng.
    func requestMode(vietnamese: Bool) {
        if let c = activeController {
            c.setVietnamese(vietnamese, remember: true)
        } else {
            activeVietnamese = vietnamese
            store.defaultVietnamese = vietnamese
            statusItem.update(vietnamese: vietnamese)
        }
    }

    /// Mở Phím Việt Key (app chạy riêng trong Contents/Helpers). Tiến trình input method này
    /// KHÔNG dùng event tap — chỉ mở app kia; người dùng tự cấp quyền Trợ năng cho app đó.
    func openKeyApp() {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/PhimVietKey.app")
        let alert = NSAlert()
        alert.messageText = L("Phím Việt Key — gõ không gạch chân ở mọi app")
        alert.informativeText = L("""
            Phím Việt Key là app chạy riêng (giống OpenKey, EVKey): xoá và gõ lại chữ bằng phím, \
            nên không có gạch chân ở Word, Chrome… nhưng cần quyền Trợ năng (Accessibility).

            Sau khi mở: bật quyền Trợ năng, rồi chọn bàn phím ABC trên thanh menu \
            (Phím Việt Key tự nghỉ khi đang chọn bộ gõ khác, kể cả bản này).
            """)
        alert.addButton(withTitle: L("Mở Phím Việt Key"))
        alert.addButton(withTitle: L("Huỷ"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                Log.app.error("open key app failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Mở app Cài đặt (nằm trong Contents/Helpers). `tab`: general | typing | macros | apps | about.
    func openSettings(tab: String?) {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/PhimVietSettings.app")
        UserDefaults.standard.set(tab ?? "general", forKey: "settingsTab")
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.phimviet.inputmethod.PhimViet.showTab"), object: tab ?? "general",
            userInfo: nil, deliverImmediately: true)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, error in
            if let error {
                Log.app.error("open settings failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
