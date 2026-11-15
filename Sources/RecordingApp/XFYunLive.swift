import Foundation

/// 讯飞真流式识别会话：持久 WebSocket，边录边送音频、实时返回 partial 文本。
/// 单连接接近官方 60s 上限时自动轮转新连接；服务端静音切断或断线时自动重连（限次）。
/// 所有状态与收发都在串行 queue 上；feed 来自音频线程，仅用 lock 保护待发送缓冲。
final class XFYunLiveSession {
    var onPartial: ((String) -> Void)?   // 当前连接进行中的文本
    var onSegment: ((String) -> Void)?   // 一段 finalized 文本（追加到全文）
    var onError: ((String) -> Void)?
    var onFinish: (() -> Void)?

    private let appId: String
    private let apiKey: String
    private let apiSecret: String
    /// 会话热词（专业词库），随首帧参数带上
    private let hotwords: String?

    private let queue = DispatchQueue(label: "xfyun.live.session")
    private let lock = NSLock()
    private var pending: [Int16] = []

    private enum Phase { case idle, streaming, finalizing, stopped }
    private var phase: Phase = .idle
    private var task: URLSessionWebSocketTask?
    private var timer: DispatchSourceTimer?
    private var sentSamples = 0
    private var firstFrameSent = false
    private var currentText = ""
    private var stopping = false
    private var retries = 0

    private let rotateThreshold = 16000 * 50   // 50s 轮转，留足余量
    private let pendingCap = 16000 * 60        // 缓冲上限，防网络长时间中断时内存膨胀
    private let maxRetries = 5

    init(appId: String, apiKey: String, apiSecret: String, hotwords: String? = nil) {
        self.appId = appId
        self.apiKey = apiKey
        self.apiSecret = apiSecret
        self.hotwords = hotwords
    }

    // MARK: - 对外接口
    func start() {
        queue.async { [weak self] in
            guard let self, self.phase == .idle else { return }
            self.stopping = false
            self.openConnection()
        }
    }

    /// 音频线程调用：仅累积待发送采样，快速返回。
    func feed(_ samples: [Int16]) {
        lock.lock()
        pending.append(contentsOf: samples)
        if pending.count > pendingCap { pending.removeFirst(pending.count - pendingCap) }
        lock.unlock()
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopping = true
            switch self.phase {
            case .streaming: self.finalizeCurrent()
            case .idle: self.finish()
            case .finalizing, .stopped: break
            }
        }
    }

    func cancel() {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopping = true
            self.finish()
        }
    }

    // MARK: - 连接（queue 上执行）
    private func openConnection() {
        guard let url = XFYunASR.makeURL(apiKey: apiKey, apiSecret: apiSecret) else {
            onError?("URL 无效")
            finish()
            return
        }
        sentSamples = 0
        firstFrameSent = false
        currentText = ""
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        phase = .streaming
        t.resume()
        receiveLoop()
        startTimer()
    }

    private func receiveLoop() {
        task?.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard self.phase != .stopped else { return }
                switch result {
                case .failure:
                    self.handleDisconnect()
                case .success(let msg):
                    self.handleMessage(msg)
                }
            }
        }
    }

    private func handleDisconnect() {
        // 收尾当前 partial
        if !currentText.isEmpty { onSegment?(currentText); currentText = "" }
        stopTimer()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        if stopping { finish(); return }
        if retries >= maxRetries {
            onError?("连接多次中断，已停止实时识别")
            finish()
            return
        }
        retries += 1
        onError?("连接中断，正在重连…")
        phase = .idle
        queue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, !self.stopping, self.phase == .idle else { return }
            self.openConnection()
        }
    }

    private func handleMessage(_ msg: URLSessionWebSocketTask.Message) {
        guard case .data(let d) = msg,
              let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            receiveLoop()
            return
        }
        let header = json["header"] as? [String: Any] ?? [:]
        if let code = header["code"] as? Int, code != 0 {
            onError?(header["message"] as? String ?? "讯飞错误 \(code)")
            stopTimer()
            task?.cancel(with: .goingAway, reason: nil)
            task = nil
            finish()   // 鉴权/业务错误不无限重连
            return
        }
        retries = 0
        let text = XFYunASR.extractText(json)
        if !text.isEmpty {
            currentText += text
            onPartial?(currentText)
        }
        if (header["status"] as? Int) == 2 {
            // 当前连接结束：输出 finalized 段，轮转或收尾
            let seg = currentText
            currentText = ""
            if !seg.isEmpty { onSegment?(seg) }
            stopTimer()
            task?.cancel(with: .normalClosure, reason: nil)
            task = nil
            if stopping { finish() } else { openConnection() }
            return
        }
        receiveLoop()
    }

    // MARK: - 定时发送（40ms 一帧）
    private func startTimer() {
        stopTimer()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.04, repeating: 0.04)
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        guard phase == .streaming, let task else { return }
        if sentSamples >= rotateThreshold {
            finalizeCurrent()
            return
        }
        lock.lock()
        let take = min(pending.count, 640)   // 40ms @16k
        let samples = take > 0 ? Array(pending.prefix(take)) : []
        if take > 0 { pending.removeFirst(take) }
        lock.unlock()

        // 无音频不发帧（首帧也等到有声音再发，避免服务端空静音计时）
        if samples.isEmpty { return }

        let status: Int
        if !firstFrameSent { status = 0; firstFrameSent = true } else { status = 1 }
        let audio = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let payload = XFYunASR.framePayload(appId: appId, status: status, audio: audio, eos: 6000,
                                            hotwords: hotwords)
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        sentSamples += samples.count
        task.send(.data(data)) { [weak self] err in
            guard let err else { return }
            self?.queue.async { self?.onError?("发送失败：\(err.localizedDescription)") }
        }
    }

    private func finalizeCurrent() {
        guard phase == .streaming, let task else { return }
        phase = .finalizing
        stopTimer()
        let payload = XFYunASR.framePayload(appId: appId, status: 2, audio: Data(), eos: 6000,
                                            hotwords: hotwords)
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            task.send(.data(data)) { _ in }
        }
        // 等 receiveLoop 收到 status==2 后轮转/收尾
    }

    private func finish() {
        guard phase != .stopped else { return }
        phase = .stopped
        stopTimer()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        onFinish?()
    }
}