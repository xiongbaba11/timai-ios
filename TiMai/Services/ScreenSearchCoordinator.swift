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
    private let listenerQueue = DispatchQueue(label: "io.xiongbaba.timai.listener")
    private let ocrQueue = DispatchQueue(label: "io.xiongbaba.timai.screenocr", qos: .userInitiated)
    private var isProcessingFrame = false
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
                if let settings = coord.settings {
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
        PiPManager.shared.updateContent(
            question: payload.query,
            answer: payload.answerSummary,
            style: settings.pipStyle
        )
        if settings.outputMode == .notification {
            postLocalNotification(title: payload.query, body: payload.answerSummary)
        }
    }

    // MARK: - Loopback TCP Receiving

    private func handleIncomingConnection(_ connection: NWConnection) {
        Task { @MainActor in self.isBroadcastConnected = true }
        var recvBuffer = Data()

        func receiveNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
                if let data = data, !data.isEmpty {
                    recvBuffer.append(data)
                    let frames = SocketFrameProtocol.decodeStream(&recvBuffer)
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
                Task { @MainActor in self?.isBroadcastConnected = false }
            }
        }
        connection.start(queue: listenerQueue)
        receiveNext()
    }

    private func handleDecodedFrame(_ frame: SocketFrame) {
        switch frame.type {
        case .jpegFrame:
            Task { @MainActor in
                self.frameCount += 1
                self.processJPEGFrame(frame.payload)
            }
        case .quickResultJSON:
            if let payload = try? JSONDecoder().decode(QuickSearchPayload.self, from: frame.payload) {
                Task { @MainActor in
                    guard let settings = self.settings else { return }
                    self.lastRecognizedText = payload.query
                    PiPManager.shared.updateContent(
                        question: payload.query,
                        answer: payload.answerSummary,
                        style: settings.pipStyle
                    )
                    if settings.outputMode == .notification {
                        self.postLocalNotification(title: payload.query, body: payload.answerSummary)
                    }
                }
            }
        case .statusEvent:
            break
        }
    }

    // MARK: - OCR + Search Pipeline

    public func processJPEGFrame(_ jpegData: Data) {
        guard !isProcessingFrame,
              let db = database,
              let engine = searchEngine,
              let settings = settings else { return }

        isProcessingFrame = true
        let cropRect = db.fetchScreenArea().normalizedRect
        let allowed = settings.selectedBankIDs
        let topN = settings.scanResultCount
        let outputMode = settings.outputMode
        let pipStyle = settings.pipStyle

        ocrQueue.async { [weak self] in
            defer {
                Task { @MainActor in self?.isProcessingFrame = false }
            }
            guard let ocr = try? VisionOCRService.recognizeText(
                imageData: jpegData,
                normalizedCropRect: cropRect,
                maxDimension: 1280,
                accurate: true
            ), ocr.text.count >= 2 else {
                return
            }

            let normalized = String(TiMaiTokenizer.normalizeForMatch(ocr.text))
            Task { @MainActor in
                guard let self = self else { return }
                // Avoid spamming identical frames
                if normalized == self.lastProcessedNormalized { return }
                self.lastProcessedNormalized = normalized
                self.lastRecognizedText = ocr.text

                let matches = engine.search(
                    query: ocr.text,
                    allowedBankIDs: allowed.isEmpty ? nil : allowed,
                    topN: topN
                )
                self.lastMatches = matches
                if let top = matches.first {
                    let ansText = matches.count == 1
                        ? "答案：\(top.item.formattedAnswerDisplay)"
                        : matches.prefix(2).enumerated().map { "\($0.offset + 1). \($0.element.item.answer)" }.joined(separator: "\n")
                    PiPManager.shared.updateContent(
                        question: top.item.question,
                        answer: ansText,
                        style: pipStyle
                    )
                    if outputMode == .notification {
                        self.postLocalNotification(title: top.item.question, body: ansText)
                    }
                } else {
                    PiPManager.shared.updateContent(
                        question: ocr.text,
                        answer: "本地题库未匹配到结果",
                        style: pipStyle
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
