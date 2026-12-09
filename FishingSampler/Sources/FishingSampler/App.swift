import SwiftUI
import ApplicationServices
import Carbon
import ScreenCaptureKit

@MainActor
final class Model: ObservableObject {
    @Published var active = false
    @Published var busy = false
    @Published var message = "开始监听后切回魔兽，听到咬钩声就按快捷键。"
    private var recorder: Recorder?
    private var key: EventHotKeyRef?
    private var fishingKey: EventHotKeyRef?
    private var loop: Task<Void, Never>?
    @Published var fishing = false
    @Published var fishingKeyReady = false
    @Published var fishingStatus = "游戏前台按 ⌃⌥F 开始或停止钓鱼"
    @Published var mouseReady = false
    @Published var mouseHint = ""
    private var checkingMouse = false

    func refreshMousePermission() {
        mouseReady = CGPreflightPostEventAccess()
        if mouseReady {
            checkingMouse = false
            mouseHint = ""
        } else if checkingMouse {
            mouseHint = AXIsProcessTrusted()
                ? "辅助功能已允许，发送鼠标事件仍待生效。请退出并重新打开本应用"
                : "请在辅助功能中允许「鱼漂声音采样」。如列表没有本应用，可用 ＋ 添加"
        }
    }

    func requestMousePermission() {
        refreshMousePermission()
        guard !mouseReady else { return }
        checkingMouse = true
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        } else {
            _ = CGRequestPostEventAccess()
        }
        refreshMousePermission()
        if !mouseReady, let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settings)
        }
    }

    private var handler: EventHandlerRef?

    func start() async {
        busy = true
        defer { busy = false }
        let r = Recorder()
        recorder = r
        r.interrupted = { [weak self, weak r] error in
            DispatchQueue.main.async {
                guard let self, let r, self.recorder === r else { return }
                self.reset()
                self.message = "监听中断：" + error.localizedDescription
            }
        }
        do {
            try await r.start()
            guard recorder === r else { return }
            active = true
            message = registerKey() ? "正在监听 · 听到咬钩声后按 ⌃⌥S 保存最近 3 秒" : "快捷键被占用，请使用窗口中的保存按钮"
        } catch {
            reset()
            let failure = error as NSError
            message = "监听启动失败（" + failure.domain + " " + String(failure.code) + "）：" + failure.localizedDescription
            if failure.domain == SCStreamErrorDomain && failure.code == SCStreamError.Code.userDeclined.rawValue {
                message += "。请在「屏幕与系统音频录制」中允许当前版本，然后重新打开应用。"
            }
        }
    }

    private func registerKey() -> Bool {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            guard InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                let model = Unmanaged<Model>.fromOpaque(context).takeUnretainedValue()
                var id = EventHotKeyID()
                guard let event, GetEventParameter(event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
                let number = id.id
                DispatchQueue.main.async {
                    if number == 2 { model.toggleFishing() } else { model.save() }
                }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr else { return false }
        }
        fishingKeyReady = RegisterEventHotKey(UInt32(kVK_ANSI_F), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x46534853, id: 2), GetApplicationEventTarget(), 0, &fishingKey) == noErr
        fishingStatus = fishingKeyReady ? "游戏前台按 ⌃⌥F 开始或停止钓鱼" : "钓鱼快捷键注册失败，请释放 ⌃⌥F 后重新监听"
        return RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x46534853, id: 1), GetApplicationEventTarget(), 0, &key) == noErr
    }

    private func reset() {
        stopFishing()
        if let fishingKey { UnregisterEventHotKey(fishingKey) }
        fishingKey = nil
        fishingKeyReady = false
        if let key { UnregisterEventHotKey(key) }
        key = nil
        active = false
        recorder = nil
    }

    func stop() async {
        busy = true
        let stream = recorder?.stream
        reset()
        do { try await stream?.stopCapture(); message = "已停止监听" }
        catch { message = error.localizedDescription }
        busy = false
    }

    private func stopFishing() {
        loop?.cancel()
        loop = nil
        recorder?.listenForBite(false)
        fishing = false
        fishingStatus = "钓鱼已停止"
    }

    func toggleFishing() {
        if fishing { stopFishing(); return }
        guard active, let r = recorder, let game = GameMouse.game() else {
            fishingStatus = FishingFailure.focus.localizedDescription
            return
        }
        guard CGPreflightPostEventAccess() else {
            fishingStatus = "请点击「授权鼠标控制」并允许辅助功能，再回到游戏启动"
            return
        }
        fishing = true
        let pid = game.processIdentifier
        loop = Task {
            do {
                // Let the user release the start hotkey before the initial cast.
                for _ in 0..<30 {
                    if NSEvent.modifierFlags.intersection([.control, .option]).isEmpty { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                guard NSEvent.modifierFlags.intersection([.control, .option]).isEmpty else { throw FishingFailure.focus }
                var casts = 0
                while true {
                    try Task.checkCancellation()
                    guard r.hasRecentAudio else { throw FishingFailure.audio }
                    casts += 1
                    fishingStatus = "第 " + String(casts) + " 杆 · 双击右键甩杆"
                    try await GameMouse.doubleClick(pid: pid)
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    try Task.checkCancellation()
                    r.listenForBite(true)
                    fishingStatus = "第 " + String(casts) + " 杆 · 等待咬钩"
                    let deadline = ProcessInfo.processInfo.systemUptime + 35
                    while !r.biteDetected {
                        guard GameMouse.game()?.processIdentifier == pid else { throw FishingFailure.focus }
                        guard r.hasRecentAudio else { throw FishingFailure.audio }
                        guard ProcessInfo.processInfo.systemUptime < deadline else { throw FishingFailure.timeout }
                        try await Task.sleep(nanoseconds: 50_000_000)
                    }
                    r.listenForBite(false)
                    fishingStatus = "第 " + String(casts) + " 杆 · 双击右键收杆"
                    try await GameMouse.doubleClick(pid: pid)
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                }
            } catch {
                guard !Task.isCancelled else { return }
                stopFishing()
                fishingStatus = error.localizedDescription
            }
        }
    }

    func save() {
        guard active, let r = recorder else { return }
        r.queue.async {
            let result = Result { try r.save() }
            DispatchQueue.main.async {
                guard self.recorder === r else { return }
                switch result {
                case .success(let url): self.message = "已保存 " + url.lastPathComponent
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }
}

@main
struct SamplerApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        Window("鱼漂声音采样", id: "sampler") {
            VStack(alignment: .leading, spacing: 16) {
                Text("鱼漂声音采样").font(.title.bold())
                Text("系统音频  ·  48 kHz  ·  单声道 WAV")
                    .foregroundStyle(.secondary)
                Text(model.message).textSelection(.enabled).frame(minHeight: 48, alignment: .leading)
                HStack {
                    Button(model.active ? "停止监听" : "开始监听") {
                        Task { if model.active { await model.stop() } else { await model.start() } }
                    }.disabled(model.busy)
                    Button("保存最近 3 秒（⌃⌥S）") { model.save() }.disabled(!model.active)
                    Button("打开样本文件夹") {
                        do {
                            try FileManager.default.createDirectory(at: Recorder.folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(Recorder.folder)
                        } catch { model.message = error.localizedDescription }
                    }
                }
                Divider()
                Text(model.fishingStatus)
                HStack {
                    Button(model.mouseReady ? "鼠标控制已授权" : "授权鼠标控制") { model.requestMousePermission() }.disabled(model.mouseReady)
                    if model.fishing { Button("停止钓鱼") { model.toggleFishing() } }
                }
                if !model.mouseHint.isEmpty { Text(model.mouseHint).foregroundStyle(.secondary) }
            }.onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
                model.refreshMousePermission()
            }.padding(24).frame(width: 470).onAppear {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
            }
        }.windowResizability(.contentSize)
    }
}
