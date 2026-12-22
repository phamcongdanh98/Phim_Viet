import Foundation

/// Loại nguồn nhập đang được chọn.
public enum SourceKind: String, Equatable {
    /// Phím Việt (input method).
    case ours
    /// Bố cục bàn phím thường (ABC, US…) — macOS tự chuyển sang loại này khi Secure Input bật.
    case layout
    /// Input method khác — luôn là lựa chọn của người dùng.
    case other
}

/// Quyết định khi nào phải chọn lại Phím Việt sau ô mật khẩu — thuần, không đụng hệ thống (test được).
///
/// macOS chuyển sang ABC khi Secure Input bật và thường tự trả lại khi tắt. Nhưng nếu nguồn nhập bị chọn lại thành
/// ABC trong lúc khoá (⌃Space, menu) thì macOS không trả lại nữa → người dùng gõ mất dấu.
public struct SourceRestorer {
    /// Phím Việt đang được dùng trước khi bị khoá (không đổi trong lúc khoá).
    public private(set) var prefersUs = false
    public private(set) var locked = false
    /// Vừa hết khoá, đang chờ macOS tự trả lại nguồn nhập.
    public private(set) var pending = false

    public init() {}

    /// Gọi khi nguồn nhập hoặc Secure Input có thể đã đổi; `locked` phải là giá trị đọc ngay lúc gọi.
    /// Trả `true` khi cần hẹn gọi `resolve` sau một lúc ngắn.
    public mutating func observe(locked now: Bool, source: SourceKind) -> Bool {
        if now {
            locked = true
            pending = false
            return false
        }
        let released = locked
        locked = false
        if source == .layout {
            if pending { return false }
            if released, prefersUs {
                pending = true
                return true
            }
        }
        pending = false
        prefersUs = source == .ours
        return false
    }

    /// Hết thời gian chờ. Trả `true` nếu phải tự chọn lại Phím Việt.
    public mutating func resolve(locked now: Bool, source: SourceKind) -> Bool {
        guard pending else { return false }
        if !now, source == .layout {
            pending = false
            return true
        }
        _ = observe(locked: now, source: source)
        return false
    }
}
