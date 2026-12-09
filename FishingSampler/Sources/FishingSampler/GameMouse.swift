import AppKit

enum FishingFailure: LocalizedError {
    case focus, event, timeout, audio
    var errorDescription: String? {
        switch self {
        case .focus: return "已暂停。请将魔兽无限服置于前台，并把鼠标放在游戏窗口内"
        case .event: return "无法发送鼠标事件，请检查辅助功能授权"
        case .timeout: return "等待 35 秒仍未识别到咬钩声，已停止"
        case .audio: return "未收到连续的系统音频，请检查游戏音量和录制权限"
        }
    }
}

enum GameMouse {
    static func game() -> NSRunningApplication? {
        let app = NSWorkspace.shared.frontmostApplication
        guard let url = app?.bundleURL, url.lastPathComponent == "World of Warcraft.app",
              url.deletingLastPathComponent().lastPathComponent == "_forever_" else { return nil }
        return app
    }

    static func location(in pid: pid_t) throws -> CGPoint {
        guard game()?.processIdentifier == pid, let point = CGEvent(source: nil)?.location,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { throw FishingFailure.focus }
        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.contains(point) else { continue }
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid else { break }
            return point
        }
        throw FishingFailure.focus
    }

    static func events(at point: CGPoint, count: Int64) throws -> (CGEvent, CGEvent) {
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .rightMouseDown, mouseCursorPosition: point, mouseButton: .right),
              let up = CGEvent(mouseEventSource: nil, mouseType: .rightMouseUp, mouseCursorPosition: point, mouseButton: .right) else { throw FishingFailure.event }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: count)
        }
        return (down, up)
    }

    @MainActor static func doubleClick(pid: pid_t) async throws {
        for count in 1...2 {
            try Task.checkCancellation()
            guard CGPreflightPostEventAccess() else { throw FishingFailure.event }
            let point = try location(in: pid)
            let (down, up) = try events(at: point, count: Int64(count))
            down.post(tap: .cghidEventTap)
            // Always release a posted down, even when the task is cancelled during the hold.
            try? await Task.sleep(nanoseconds: 32_000_000)
            if game()?.processIdentifier == pid { up.post(tap: .cghidEventTap) }
            else { up.postToPid(pid) }
            if count == 1 { try await Task.sleep(nanoseconds: 75_000_000) }
        }
        try Task.checkCancellation()
    }
}
