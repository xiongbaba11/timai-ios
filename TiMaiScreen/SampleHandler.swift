import Foundation
import ReplayKit
import Network
import CoreImage
import CoreMedia
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

/// iOS 15.4 safe ReplayKit Broadcast Upload Extension.
/// - Software CIContext (ZERO GPU/Metal contention with foreground apps).
/// - Never blocks `processSampleBuffer`: drops frames when busy or within throttle window.
/// - Offloads downscaling & JPEG encoding to a `.utility` serial queue with strict autoreleasepool.
/// - 3-second backoff on loopback TCP reconnects.
final class SampleHandler: RPBroadcastSampleHandler {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: true])
    private let encodeQueue = DispatchQueue(label: "io.xiongbaba.timai.screen.encode", qos: .utility)
    private let sendQueue = DispatchQueue(label: "io.xiongbaba.timai.screen.send", qos: .utility)
    private let stateLock = NSLock()

    private var connection: NWConnection?
    private var isConnected = false
    private var isConnecting = false
    private var lastConnectAttempt: TimeInterval = 0

    private var lastFrameTimestamp: TimeInterval = 0
    private var isEncoding = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        stateLock.lock()
        lastFrameTimestamp = 0
        isEncoding = false
        stateLock.unlock()
        connectLoopbackIfNeeded()
        AppGroupConstants.sharedDefaults.set(Date().timeIntervalSince1970, forKey: AppGroupConstants.DefaultsKey.broadcastLastActive)
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {
        connectLoopbackIfNeeded()
    }

    override func broadcastFinished() {
        AppGroupConstants.postDarwinNotification(AppGroupConstants.darwinBroadcastStopped)
        sendQueue.async { [weak self] in
            self?.connection?.cancel()
            self?.connection = nil
            self?.isConnected = false
            self?.isConnecting = false
        }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }

        let now = Date().timeIntervalSince1970
        let interval = max(1.0, currentThrottleInterval())

        stateLock.lock()
        guard !isEncoding, now - lastFrameTimestamp >= interval else {
            stateLock.unlock()
            return
        }
        isEncoding = true
        lastFrameTimestamp = now
        stateLock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            finishEncoding()
            return
        }

        // Dispatch immediately off ReplayKit's callback thread to avoid compositor stalls
        encodeQueue.async { [weak self, pixelBuffer] in
            defer { self?.finishEncoding() }
            guard let self = self else { return }
            autoreleasepool {
                guard let jpegData = self.encodeJPEG(from: pixelBuffer, maxDimension: 720, quality: 0.55) else { return }
                AppGroupConstants.sharedDefaults.set(now, forKey: AppGroupConstants.DefaultsKey.broadcastLastActive)
                self.deliverFrame(jpegData)
            }
        }
    }

    private func finishEncoding() {
        stateLock.lock()
        isEncoding = false
        stateLock.unlock()
    }

    private func currentThrottleInterval() -> TimeInterval {
        let rawPerf = AppGroupConstants.sharedDefaults.object(forKey: AppGroupConstants.DefaultsKey.perfLevel) as? Int ?? 1
        switch rawPerf {
        case 0: return 0.8
        case 1: return 1.2
        case 2: return 1.8
        case 3: return 2.5
        default: return 3.5
        }
    }

    private func encodeJPEG(from pixelBuffer: CVPixelBuffer, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        var ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        let maxSide = max(extent.width, extent.height)
        if maxSide > maxDimension && maxSide > 0 {
            let scale = maxDimension / maxSide
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    private func connectLoopbackIfNeeded() {
        sendQueue.async { [weak self] in
            guard let self = self, !self.isConnected, !self.isConnecting else { return }
            let now = Date().timeIntervalSince1970
            guard now - self.lastConnectAttempt >= 3.0 else { return }
            self.lastConnectAttempt = now

            guard let port = NWEndpoint.Port(rawValue: AppGroupConstants.localSocketPort) else { return }
            self.isConnecting = true

            let conn = NWConnection(
                host: NWEndpoint.Host(AppGroupConstants.localSocketHost),
                port: port,
                using: .tcp
            )
            conn.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    self.isConnected = true
                    self.isConnecting = false
                case .failed, .cancelled:
                    self.isConnected = false
                    self.isConnecting = false
                    self.connection = nil
                default:
                    break
                }
            }
            self.connection = conn
            conn.start(queue: self.sendQueue)
        }
    }

    private func deliverFrame(_ jpegData: Data) {
        sendQueue.async { [weak self] in
            guard let self = self else { return }
            if self.isConnected, let conn = self.connection {
                let packet = SocketFrameProtocol.encode(type: .jpegFrame, payload: jpegData)
                conn.send(content: packet, completion: .contentProcessed { error in
                    if error != nil {
                        self.isConnected = false
                        self.connection?.cancel()
                        self.connection = nil
                        self.writeFallbackFrame(jpegData)
                    }
                })
            } else {
                self.writeFallbackFrame(jpegData)
                self.connectLoopbackIfNeeded()
            }
        }
    }

    private func writeFallbackFrame(_ jpegData: Data) {
        let url = AppGroupConstants.latestFrameURL
        try? jpegData.write(to: url, options: .atomic)
        AppGroupConstants.postDarwinNotification(AppGroupConstants.darwinFrameReady)
    }
}
