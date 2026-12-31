import Foundation
import AVKit
import AVFoundation
import UIKit
import CoreVideo
import CoreMedia
import Combine

/// iOS 15.4 native Picture-in-Picture floating answer card backed by
/// AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:playbackDelegate:).
@MainActor
public final class PiPManager: NSObject, ObservableObject {
    public static let shared = PiPManager()

    @Published public private(set) var isPiPActive = false
    @Published public private(set) var isSupported = AVPictureInPictureController.isPictureInPictureSupported()
    @Published public private(set) var statusMessage = "就绪"

    public let displayLayer = AVSampleBufferDisplayLayer()
    private var pipController: AVPictureInPictureController?
    private weak var hostView: UIView?
    private var lastQuestion = "等待识别题目…"
    private var lastAnswer = "开始录屏或触发快捷指令后，答案将在此实时显示。"
    private var lastStyle: PiPStyleConfig = .default

    private let renderWidth = 960
    private let renderHeight = 360

    private override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor(hex: PiPStyleConfig.default.backgroundHex).cgColor
        setupController()
    }

    public func attach(to view: UIView) {
        if hostView !== view {
            displayLayer.removeFromSuperlayer()
            displayLayer.frame = view.bounds.isEmpty ? CGRect(x: 0, y: 0, width: 320, height: 120) : view.bounds
            view.layer.addSublayer(displayLayer)
            hostView = view
        }
        render(question: lastQuestion, answer: lastAnswer, style: lastStyle)
    }

    private func ensureWindowAttachment() {
        if hostView?.window != nil { return }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) ??
            UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else {
            return
        }
        let container = UIView(frame: CGRect(x: 8, y: -200, width: 320, height: 120))
        container.isUserInteractionEnabled = false
        container.alpha = 0.01
        window.addSubview(container)
        attach(to: container)
    }

    private func setupController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            statusMessage = "当前设备不支持画中画"
            return
        }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.pipController = controller
    }

    public func start(style: PiPStyleConfig) {
        self.lastStyle = style
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            statusMessage = "当前设备不支持画中画"
            return
        }
        ensureWindowAttachment()
        SilentAudioKeeper.shared.start()
        if pipController == nil { setupController() }
        render(question: lastQuestion, answer: lastAnswer, style: style)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, let pip = self.pipController else { return }
            if !pip.isPictureInPictureActive {
                pip.startPictureInPicture()
            }
        }
    }

    public func stop() {
        pipController?.stopPictureInPicture()
        isPiPActive = false
        statusMessage = "已停止"
    }

    public func updateContent(question: String, answer: String, style: PiPStyleConfig) {
        self.lastQuestion = question
        self.lastAnswer = answer
        self.lastStyle = style
        render(question: question, answer: answer, style: style)
    }

    public func refreshStyle(_ style: PiPStyleConfig) {
        self.lastStyle = style
        render(question: lastQuestion, answer: lastAnswer, style: style)
    }

    private func render(question: String, answer: String, style: PiPStyleConfig) {
        guard let sampleBuffer = Self.makeSampleBuffer(
            width: renderWidth,
            height: renderHeight,
            question: question,
            answer: answer,
            style: style
        ) else { return }
        if displayLayer.status == .failed {
            displayLayer.flush()
        }
        displayLayer.flush()
        displayLayer.enqueue(sampleBuffer)
    }

    private static func makeSampleBuffer(
        width: Int,
        height: Int,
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

        // Flip into UIKit top-left coordinates for NSAttributedString drawing
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        let padX: CGFloat = 34
        let padY: CGFloat = 24
        let contentW = CGFloat(width) - padX * 2

        let qFontSize: CGFloat = 26
        let aFontSize: CGFloat = max(22, min(58, qFontSize * CGFloat(style.answerToQuestionFontRatio)))

        let qPara = NSMutableParagraphStyle()
        qPara.lineBreakMode = .byTruncatingTail
        qPara.lineSpacing = 4

        let aPara = NSMutableParagraphStyle()
        aPara.lineBreakMode = .byTruncatingTail
        aPara.lineSpacing = 5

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

        // Subtle divider capsule badge
        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 18, weight: .semibold),
            .foregroundColor: aColor.withAlphaComponent(0.85)
        ]
        ("题脉" as NSString).draw(at: CGPoint(x: padX, y: padY - 6), withAttributes: badgeAttrs)

        let qTop = padY + 26
        let qLineH = qFontSize * 1.32
        let qMaxH = min(CGFloat(style.questionMaxLines) * qLineH, CGFloat(height) * 0.42)
        let qRect = CGRect(x: padX, y: qTop, width: contentW, height: qMaxH)
        (question as NSString).draw(with: qRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: qAttrs, context: nil)

        // Hairline separator
        let sepY = qTop + qMaxH + 10
        ctx.setFillColor(qColor.withAlphaComponent(0.18).cgColor)
        ctx.fill(CGRect(x: padX, y: sepY, width: contentW, height: 2))

        let aTop = sepY + 14
        let aLineH = aFontSize * 1.30
        let aAvailH = max(44, min(CGFloat(style.answerMaxLines) * aLineH, CGFloat(height) - aTop - 16))
        let aRect = CGRect(x: padX, y: aTop, width: contentW, height: aAvailH)
        (answer as NSString).draw(with: aRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: aAttrs, context: nil)

        // Wrap CVPixelBuffer into CMSampleBuffer
        var formatDesc: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc = formatDesc else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 1),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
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
        Task { @MainActor in
            self.isPiPActive = true
            self.statusMessage = "画中画运行中"
        }
    }

    nonisolated public func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = false
            self.statusMessage = "画中画已关闭"
        }
    }

    nonisolated public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            self.isPiPActive = false
            self.statusMessage = "启动失败：\(error.localizedDescription)"
        }
    }
}

extension PiPManager: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}

    nonisolated public func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    nonisolated public func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    nonisolated public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        completionHandler()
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
