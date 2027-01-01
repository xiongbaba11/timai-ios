import Foundation
import Network
import UserNotifications
import Combine

/// Coordinates local loopback TCP frames from TiMaiScreen (ReplayKit),
/// Darwin notification fallback events, Vision OCR, SearchEngine lookup,
/// and live PiP / local notification delivery.
@MainActor
public final class ScreenSearchCoordinator: ObservableObject {
    public static let shared = ScreenSearchCoordinator()

    @Published public private(set) var isListening = false
    @Published public private(set) var isBroadcastConnected = false
    @Published public private(set) var lastRecognizedText = ""
    @Published public private(set) var lastMatches: [SearchMatch] = []
    @Published public private(set) var lastError: String?
    @Published public private(set) var frameCount = 0

    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "io.xiongbaba.timai.listener", qos: .utility)
    private let ocrQueue = DispatchQueue(label: "io.xiongbaba.timai.screenocr", qos: .utility)
    private var isProcessingFrame = false
    private var lastOCRRunTimestamp: TimeInterval = 0
    private var lastProcessedNormalized = ""
    private var observersRegistered = false

    private weak var searchEngine: SearchEngine?
    private weak var settings: SettingsStore?
    private weak var database: TiMaiDatabase?

    private init() {}

    public func configure(database: TiMaiDatabase, searchEngine: SearchEngine, settings: SettingsStore) {
        self.database = database
        self.searchEngine = searchEngine
        self.settings = settings
        registerDarwinObserversIfNeeded()
    }

    deinit {
        if observersRegistered {
            CFNotificationCenterRemoveEveryObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                Unmanaged.passUnretained(self).toOpaque()
            )
        }
    }

    public func startListening() {
        guard !isListening else { return }
        SilentAudioKeeper.shared.start()
        do {
            guard let port = NWEndpoint.Port(rawValue: AppGroupConstants.localSocketPort) else { return }
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: NWEndpoint.Host(AppGroupConstants.localSocketHost),
                port: port
            )
            let listener = try NWListener(using: params)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.isListening = true
                        self?.lastError = nil
                    case .failed(let err):
                        self?.isListening = false
                        self?.lastError = "本地接收服务异常：\(err.localizedDescription)"
                    case .cancelled:
                        self?.isListening = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleIncomingConnection(conn)
            }
            listener.start(queue: listenerQueue)
            self.listener = listener
        } catch {
            self.lastError = "启动接收服务失败：\(error.localizedDescription)"
        }
    }

    public func stopAll() {
        listener?.cancel()
        listener = nil
        isListening = false
        isBroadcastConnected = false
        PiPManager.shared.stop()
        SilentAudioKeeper.shared.stop()
    }

    public func requestNotificationPermissionIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge]) { _, _ in }
    }

    // MARK: - Darwin Fallback Observers

    private func registerDarwinObserversIfNeeded() {
        guard !observersRegistered else { return }
        observersRegistered = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()

        let frameCallback: CFNotificationCallback = { _, obs, _, _, _ in
            guard let obs = obs else { return }
            let coord = Unmanaged<ScreenSearchCoordinator>.fromOpaque(obs).takeUnretainedValue()
            Task { @MainActor in coord.handleDarwinFrameFallback() }
        }
        CFNotificationCenterAddObserver(
            center, observer, frameCallback,
            AppGroupConstants.darwinFrameReady as CFString, nil, .deliverImmediately
        )

        let quickCallback: CFNotificationCallback = { _, obs, _, _, _ in
            guard let obs = obs else { return }
            let coord = Unmanaged<ScreenSearchCoordinator>.fromOpaque(obs).takeUnretainedValue()
            Task { @MainActor in coord.handleDarwinQuickResult() }
        }
        CFNotificationCenterAddObserver(
            center, observer, quickCallback,
            AppGroupConstants.darwinQuickResultReady as CFString, nil, .deliverImmediately
        )

        let stopCallback: CFNotificationCallback = { _, obs, _, _, _ in
            guard let obs = obs else { return }
            let coord = Unmanaged<ScreenSearchCoordinator>.fromOpaque(obs).takeUnretainedValue()
            Task { @MainActor in
                coord.isBroadcastConnected = false
                if PiPManager.shared.isPiPActive, let settings = coord.settings {
                    PiPManager.shared.updateContent(
                        question: "录屏识题已结束",
                        answer: "点击关闭悬浮窗，或重新发起录屏。",
                        style: settings.pipStyle
                    )
                }
            }
        }
        CFNotificationCenterAddObserver(
            center, observer, stopCallback,
            AppGroupConstants.darwinBroadcastStopped as CFString, nil, .deliverImmediately
        )
    }

    private func handleDarwinFrameFallback() {
        guard !isBroadcastConnected else { return }
        if let data = try? Data(contentsOf: AppGroupConstants.latestFrameURL), !data.isEmpty {
            processJPEGFrame(data)
        }
    }

    private func handleDarwinQuickResult() {
        guard let settings = settings, let payload = settings.readQuickResult() else { return }
        lastRecognizedText = payload.query
        if PiPManager.shared.isPiPActive {
            PiPManager.shared.updateContent(
                question: payload.query,
                answer: payload.answerSummary,
                style: settings.pipStyle
            )
        }
        if settings.outputMode == .notification {
            postLocalNotification(title: payload.query, body: payload.answerSummary)
        }
    }

    // MARK: - Loopback TCP Receiving

    private nonisolated func handleIncomingConnection(_ connection: NWConnection) {
        Task { @MainActor [weak self] in self?.isBroadcastConnected = true }
        final class StreamState {
            var buffer = Data()
        }
        let stream = StreamState()

        func receiveNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
                if let data = data, !data.isEmpty {
                    stream.buffer.append(data)
                    let frames = SocketFrameProtocol.decodeStream(&stream.buffer)
                    for frame in frames {
                        self?.handleDecodedFrame(frame)
                    }
                }
                if isComplete || error != nil {
                    connection.cancel()
                    return
                }
                receiveNext()
            }
        }

        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state {
                Task { @MainActor [weak self] in self?.isBroadcastConnected = false }
            }
        }
        connection.start(queue: listenerQueue)
        receiveNext()
    }

    private nonisolated func handleDecodedFrame(_ frame: SocketFrame) {
        switch frame.type {
        case .jpegFrame:
            let payload = frame.payload
            Task { @MainActor [weak self] in
                self?.frameCount += 1
                self?.processJPEGFrame(payload)
            }
        case .quickResultJSON:
            if let payload = try? JSONDecoder().decode(QuickSearchPayload.self, from: frame.payload) {
                let query = payload.query
                let summary = payload.answerSummary
                Task { @MainActor [weak self] in
                    guard let self = self, let settings = self.settings else { return }
                    self.lastRecognizedText = query
                    if PiPManager.shared.isPiPActive {
                        PiPManager.shared.updateContent(
                            question: query,
                            answer: summary,
                            style: settings.pipStyle
                        )
                    }
                    if settings.outputMode == .notification {
                        self.postLocalNotification(title: query, body: summary)
                    }
                }
            }
        case .statusEvent:
            break
        }
    }

    // MARK: - OCR + Search Pipeline

    public func processJPEGFrame(_ jpegData: Data) {
        let now = Date().timeIntervalSince1970
        guard !isProcessingFrame,
              now - lastOCRRunTimestamp >= 1.0,
              let db = database,
              searchEngine != nil,
              settings != nil else { return }

        isProcessingFrame = true
        lastOCRRunTimestamp = now
        let cropRect = db.fetchScreenArea().normalizedRect

        ocrQueue.async { [weak self] in
            defer {
                Task { @MainActor [weak self] in self?.isProcessingFrame = false }
            }
            // CRITICAL: Force CPU-only Vision OCR in background to prevent iOS 15.4 Metal/GPU contention
            guard let ocr = try? VisionOCRService.recognizeText(
                imageData: jpegData,
                normalizedCropRect: cropRect,
                maxDimension: 960,
                accurate: true,
                usesCPUOnly: true
            ), ocr.text.count >= 2 else {
                return
            }

            let recognized = ocr.text
            let normalized = String(TiMaiTokenizer.normalizeForMatch(recognized))
            Task { @MainActor [weak self] in
                guard let self = self,
                      let engine = self.searchEngine,
                      let settings = self.settings else { return }
                // Avoid spamming identical frames
                if normalized == self.lastProcessedNormalized { return }
                self.lastProcessedNormalized = normalized
                self.lastRecognizedText = recognized

                let allowed = settings.selectedBankIDs
                let matches = engine.search(
                    query: recognized,
                    allowedBankIDs: allowed.isEmpty ? nil : allowed,
                    topN: settings.scanResultCount
                )
                self.lastMatches = matches
                if let top = matches.first {
                    let ansText = matches.count == 1
                        ? "答案：\(top.item.formattedAnswerDisplay)"
                        : matches.prefix(2).enumerated().map { "\($0.offset + 1). \($0.element.item.answer)" }.joined(separator: "\n")
                    if PiPManager.shared.isPiPActive {
                        PiPManager.shared.updateContent(
                            question: top.item.question,
                            answer: ansText,
                            style: settings.pipStyle
                        )
                    }
                    if settings.outputMode == .notification {
                        self.postLocalNotification(title: top.item.question, body: ansText)
                    }
                } else if PiPManager.shared.isPiPActive {
                    PiPManager.shared.updateContent(
                        question: recognized,
                        answer: "本地题库未匹配到结果",
                        style: settings.pipStyle
                    )
                }
            }
        }
    }

    public func postLocalNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = String(title.prefix(60))
        content.body = String(body.prefix(180))
        content.sound = nil
        let req = UNNotificationRequest(identifier: "tm.screen.\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
