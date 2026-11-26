import Carbon
import Foundation
import IOKit

/// Trạng thái Secure Input của macOS. Khi bật (thường do ô mật khẩu; Chrome đôi khi quên tắt), macOS khoá mọi bộ gõ
/// không phải của Apple — Phím Việt bị mờ trong menu nguồn nhập, Phím Việt Key không nhận phím. Không thể và không
/// được vượt qua; chỉ báo cho người dùng biết app nào đang giữ và cách xử lý.
public struct SecureInputState: Equatable {
    public let enabled: Bool
    public let ownerPID: Int32?
    public let ownerName: String?

    public init(enabled: Bool, ownerPID: Int32?, ownerName: String?) {
        self.enabled = enabled
        self.ownerPID = ownerPID
        self.ownerName = ownerName
    }

    public static let off = SecureInputState(enabled: false, ownerPID: nil, ownerName: nil)

    /// Dòng báo chính (nil khi không bị khoá).
    public var message: String? {
        guard enabled else { return nil }
        return "\(ownerName ?? "Một ứng dụng") đang khoá bộ gõ (Secure Input)"
    }

    /// Cách xử lý (nil khi không bị khoá).
    public var hint: String? {
        guard enabled else { return nil }
        return "Rời ô mật khẩu; nếu vẫn bị: thoát \(ownerName ?? "ứng dụng đó") (⌘Q) rồi mở lại"
    }
}

public enum SecureInput {
    /// PID tiến trình đang giữ Secure Input (đọc từ IORegistry, không cần quyền gì).
    public static func ownerPID() -> Int32? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        guard let users = IORegistryEntryCreateCFProperty(
            root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]]
        else { return nil }
        for u in users {
            if let p = u["kCGSSessionSecureInputPID"] as? Int, p > 0 { return Int32(p) }
        }
        return nil
    }

    /// Trạng thái hiện tại; `name` tra tên app theo PID (truyền vào để không phụ thuộc AppKit).
    public static func current(name: (Int32) -> String?) -> SecureInputState {
        guard IsSecureEventInputEnabled() else { return .off }
        let pid = ownerPID()
        return SecureInputState(enabled: true, ownerPID: pid, ownerName: pid.flatMap(name))
    }
}
