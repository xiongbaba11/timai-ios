import Foundation
import AVKit
import AVFoundation
import SwiftUI
import UIKit
import CoreVideo
import CoreMedia
import Combine

/// Thread-safe flag shared with nonisolated AVPictureInPictureSampleBufferPlaybackDelegate callbacks.
private final class PiPPlaybackStateBox {
    private let lock = NSLock()
    private var _isPaused = true

    var isPaused: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _isPaused }
        set { lock.lock(); _isPaused = newValue; lock.unlock() }
    }
}

/// iOS 15.4 safe Picture-in-Picture manager.
/// - Fully lazy: creates AVSampleBufferDisplayLayer & AVPictureInPictureController ONLY when user calls `start(style:)`.
/// - Disables `canStartPictureInPictureAutomaticallyFromInline` to prevent SpringBoard/Pegasus hangs on app switch.
/// - Uses a valid CMTimebase and renders frames off the main thread at 640×240 with deduplication.
/// - Completely tears down layer & controller on stop.
@MainActor
public final class PiPManager: NSObject, ObservableObject {
    public static let shared = PiPManager()

    @Published public private(set) var isSessionPrepared = false
    @Published public private(set) var isPiPActive = false
    @Published public private(set) var isSupported = AVPictureInPictureController.isPictureInPictureSupported()
    @Published public private(set) var statusMessage = "就绪"

    public private(set) var displayLayer: AVSampleBufferDisplayLayer?
    private var pipController: AVPictureInPictureController?
    private weak var hostView: UIView?
    private var possibleObserver: NSKeyValueObservation?
    private var startRetryWorkItem: DispatchWorkItem?
    private let playbackState = PiPPlaybackStateBox()
    private let renderQueue = DispatchQueue(label: "io.xiongbaba.timai.pip.render", qos: .utility)

    private var lastQuestion = "等待识别题目…"
    private var lastAnswer = "开始录屏或触发快捷指令后，答案将在此实时显示。"
    private var lastStyle: PiPStyleConfig = .default
    private var lastRenderedSignature = ""

    private let renderWidth = 640
    private let renderHeight = 240

    private override init() {
        super.init()
    }

    public func attach(to view: UIView) {
        hostView = view
        guard let layer = displayLayer else { return }
        if layer.superlayer !== view.layer {
            layer.removeFromSuperlayer()
            layer.frame = view.bounds.isEmpty ? CGRect(x: 0, y: 0, width: 160, height: 60) : view.bounds
            view.layer.addSublayer(layer)
        } else {
            layer.frame = view.bounds.isEmpty ? CGRect(x: 0, y: 0, width: 160, height: 60) : view.bounds
        }
        renderIfNeeded(question: lastQuestion, answer: lastAnswer, style: lastStyle, force: true)
    }

    public func detach(from view: UIView) {
        if hostView === view {
            displayLayer?.removeFromSuperlayer()
            hostView = nil
        }
    }

    public func start(style: PiPStyleConfig) {
        self.lastStyle = style
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            statusMessage = "当前设备不支持画中画"
            return
        }

        // Prevent duplicate startups
        if isPiPActive {
            renderIfNeeded(question: lastQuestion, answer: lastAnswer, style: style, force: true)
            return
        }

        prepareSessionIfNeeded()
        isSessionPrepared = true
        playbackState.isPaused = false
        statusMessage = "正在准备画中画…"
        SilentAudioKeeper.shared.start()

        // Ensure initial frame is queued before asking AVKit to enter PiP
        renderIfNeeded(question: lastQuestion, answer: lastAnswer, style: style, force: true)
        scheduleStartAttempt(remainingAttempts: 8)
    }

    public func stop() {
        startRetryWorkItem?.cancel()
        startRetryWorkItem = nil
        if let pip = pipController, pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        }
        tearDownSession()
        statusMessage = "已停止"
    }

    public func updateContent(question: String, answer: String, style: PiPStyleConfig) {
        self.lastQuestion = question
        self.lastAnswer = answer
        self.lastStyle = style
        guard isSessionPrepared || isPiPActive else { return }
        renderIfNeeded(question: question, answer: answer, style: style, force: false)
    }

    public func refreshStyle(_ style: PiPStyleConfig) {
        self.lastStyle = style
        guard isPiPActive else { return }
        renderIfNeeded(question: lastQuestion, answer: lastAnswer, style: style, force: true)
    }

    private func prepareSessionIfNeeded() {
        if displayLayer == nil {
            let layer = AVSampleBufferDisplayLayer()
            layer.videoGravity = .resizeAspect
            layer.backgroundColor = UIColor(hex: lastStyle.backgroundHex).cgColor
            var timebase: CMTimebase?
            let status = CMTimebaseCreateWithSourceClock(
                allocator: kCFAllocatorDefault,
                sourceClock: CMClockGetHostTimeClock(),
                timebaseOut: &timebase
            )
            if status == noErr, let tb = timebase {
                CMTimebaseSetTime(tb, time: CMClockGetTime(CMClockGetHostTimeClock()))
                CMTimebaseSetRate(tb, rate: 1.0)
                layer.controlTimebase = tb
            }
            self.displayLayer = layer
            if let host = hostView {
                layer.frame = host.bounds.isEmpty ? CGRect(x: 0, y: 0, width: 160, height: 60) : host.bounds
                host.layer.addSublayer(layer)
            }
        }

        if pipController == nil, let layer = displayLayer {
            let source = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: layer,
                playbackDelegate: self
            )
            let controller = AVPictureInPictureController(contentSource: source)
            controller.delegate = self
            controller.requiresLinearPlayback = true
            // CRITICAL: Never allow automatic inline-to-PiP transition on app switch (causes iOS 15.4 freeze)
            controller.canStartPictureInPictureAutomaticallyFromInline = false
            self.pipController = controller
            self.possibleObserver = controller.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] _, change in
                if change.newValue == true {
                    Task { @MainActor [weak self] in
                        self?.attemptStartIfPossible()
                    }
                }
            }
        }
    }

    private func scheduleStartAttempt(remainingAttempts: Int) {
        startRetryWorkItem?.cancel()
        guard remainingAttempts > 0, isSessionPrepared, !isPiPActive else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.isSessionPrepared, !self.isPiPActive else { return }
                if self.attemptStartIfPossible() {
                    return
                }
                self.renderIfNeeded(question: self.lastQuestion, answer: self.lastAnswer, style: self.lastStyle, force: true)
                self.scheduleStartAttempt(remainingAttempts: remainingAttempts - 1)
            }
        }
        startRetryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    @discardableResult
    private func attemptStartIfPossible() -> Bool {
        guard isSessionPrepared, !isPiPActive, let pip = pipController else { return false }
        guard hostView?.window != nil, pip.isPictureInPicturePossible else { return false }
        startRetryWorkItem?.cancel()
        startRetryWorkItem = nil
        pip.startPictureInPicture()
        return true
    }

    private func tearDownSession() {
        startRetryWorkItem?.cancel()
        startRetryWorkItem = nil
        possibleObserver?.invalidate()
        possibleObserver = nil
        playbackState.isPaused = true

        if let pip = pipController {
            pip.delegate = nil
        }
        pipController = nil

        if let layer = displayLayer {
            layer.flushAndRemoveImage()
            layer.removeFromSuperlayer()
        }
        displayLayer = nil

        lastRenderedSignature = ""
        isPiPActive = false
        isSessionPrepared = false

        if !ScreenSearchCoordinator.shared.isListening {
            SilentAudioKeeper.shared.stop()
        }
    }

    private func renderIfNeeded(question: String, answer: String, style: PiPStyleConfig, force: Bool) {
        let sig = "\(question)|\(answer)|\(style.backgroundHex)|\(style.questionHex)|\(style.answerHex)|\(style.questionMaxLines)|\(style.answerMaxLines)|\(style.answerToQuestionFontRatio)"
        if !force && sig == lastRenderedSignature { return }
        lastRenderedSignature = sig

        let width = renderWidth
        let height = renderHeight
        let pts: CMTime
        if let tb = displayLayer?.controlTimebase {
            pts = CMTimebaseGetTime(tb)
        } else {
            pts = CMClockGetTime(CMClockGetHostTimeClock())
        }

        renderQueue.async { [weak self] in
            guard let sb = Self.makeSampleBuffer(
                width: width,
                height: height,
                pts: pts,
                question: question,
                answer: answer,
                style: style
            ) else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self = self,
                      self.isSessionPrepared || self.isPiPActive,
                      let layer = self.displayLayer else { return }
                if layer.status == .failed {
                    layer.flush()
                }
                if layer.isReadyForMoreMediaData {
                    layer.enqueue(sb)
                }
            }
        }
    }

    private static func makeSampleBuffer(
        width: Int,
        height: Int,
        pts: CMTime,
        question: String,
        answer: String,
        style: PiPStyleConfig
    ) -> CMSampleBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]
        var pixelBufferOpt: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBufferOpt
        )
        guard status == kCVReturnSuccess, let pixelBuffer = pixelBufferOpt else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddr = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: baseAddr,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        let bgColor = UIColor(hex: style.backgroundHex)
        let qColor = UIColor(hex: style.questionHex)
        let aColor = UIColor(hex: style.answerHex)

        ctx.setFillColor(bgColor.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        let padX: CGFloat = 24
        let padY: CGFloat = 16
        let contentW = CGFloat(width) - padX * 2

        let qFontSize: CGFloat = 18
        let aFontSize: CGFloat = max(15, min(38, qFontSize * CGFloat(style.answerToQuestionFontRatio)))

        let qPara = NSMutableParagraphStyle()
        qPara.lineBreakMode = .byTruncatingTail
        qPara.lineSpacing = 3

        let aPara = NSMutableParagraphStyle()
        aPara.lineBreakMode = .byTruncatingTail
        aPara.lineSpacing = 3

        let qAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: qFontSize, weight: .medium),
            .foregroundColor: qColor,
            .paragraphStyle: qPara
        ]
        let aAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: aFontSize, weight: .bold),
            .foregroundColor: aColor,
            .paragraphStyle: aPara
        ]

        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: aColor.withAlphaComponent(0.85)
        ]
        ("题脉" as NSString).draw(at: CGPoint(x: padX, y: padY - 3), withAttributes: badgeAttrs)

        let qTop = padY + 18
        let qLineH = qFontSize * 1.32
        let qMaxH = min(CGFloat(style.questionMaxLines) * qLineH, CGFloat(height) * 0.42)
        let qRect = CGRect(x: padX, y: qTop, width: contentW, height: qMaxH)
        (question as NSString).draw(with: qRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: qAttrs, context: nil)

        let sepY = qTop + qMaxH + 7
        ctx.setFillColor(qColor.withAlphaComponent(0.18).cgColor)
        ctx.fill(CGRect(x: padX, y: sepY, width: contentW, height: 1.5))

        let aTop = sepY + 10
        let aLineH = aFontSize * 1.30
        let aAvailH = max(32, min(CGFloat(style.answerMaxLines) * aLineH, CGFloat(height) - aTop - 12))
        let aRect = CGRect(x: padX, y: aTop, width: contentW, height: aAvailH)
        (answer as NSString).draw(with: aRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: aAttrs, context: nil)

        var formatDesc: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc = formatDesc else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 2),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let sb = sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sb
    }
}

extension PiPManager: AVPictureInPictureControllerDelegate {
    nonisolated public func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            self?.isPiPActive = true
            self?.statusMessage = "画中画运行中"
        }
    }

    nonisolated public func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            self?.tearDownSession()
            self?.statusMessage = "画中画已关闭"
        }
    }

    nonisolated public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.tearDownSession()
            self?.statusMessage = "启动失败：\(error.localizedDescription)"
        }
    }
}

extension PiPManager: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        playbackState.isPaused = !playing
    }

    nonisolated public func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated public func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        playbackState.isPaused
    }

    nonisolated public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}

/// In-bounds SwiftUI host view mounted strictly when PiPManager.isSessionPrepared == true.
struct PiPHostLayerView: UIViewRepresentable {
    let manager: PiPManager

    func makeUIView(context: Context) -> HostContainerView {
        let view = HostContainerView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onLayout = { [weak manager] container in
            Task { @MainActor in
                manager?.attach(to: container)
            }
        }
        Task { @MainActor in
            manager.attach(to: view)
        }
        return view
    }

    func updateUIView(_ uiView: HostContainerView, context: Context) {
        Task { @MainActor in
            manager.attach(to: uiView)
        }
    }

    static func dismantleUIView(_ uiView: HostContainerView, coordinator: ()) {
        Task { @MainActor in
            PiPManager.shared.detach(from: uiView)
        }
    }

    final class HostContainerView: UIView {
        var onLayout: ((UIView) -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?(self)
        }
    }
}

public extension UIColor {
    convenience init(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        if cleaned.count == 6 {
            self.init(
                red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
                green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
                blue: CGFloat(rgb & 0xFF) / 255.0,
                alpha: 1.0
            )
        } else {
            self.init(red: 0.08, green: 0.09, blue: 0.14, alpha: 1.0)
        }
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}
