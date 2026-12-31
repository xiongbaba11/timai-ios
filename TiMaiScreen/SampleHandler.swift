import Foundation
import ReplayKit
import Network
import CoreImage
import CoreMedia
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

final class SampleHandler: RPBroadcastSampleHandler {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let sendQueue = DispatchQueue(label: "io.xiongbaba.timai.screen.send")
    private var connection: NWConnection?
    private var isConnected = false
    private var lastFrameTimestamp: TimeInterval = 0
    private var isConnecting = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        lastFrameTimestamp = 0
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
        let interval = currentThrottleInterval()
        guard now - lastFrameTimestamp >= interval else { return }
        lastFrameTimestamp = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        autoreleasepool {
            guard let jpegData = encodeJPEG(from: pixelBuffer, maxDimension: 1080, quality: 0.68) else { return }
            AppGroupConstants.sharedDefaults.set(now, forKey: AppGroupConstants.DefaultsKey.broadcastLastActive)
            deliverFrame(jpegData)
        }
    }

    private func currentThrottleInterval() -> TimeInterval {
        let rawPerf = AppGroupConstants.sharedDefaults.object(forKey: AppGroupConstants.DefaultsKey.perfLevel) as? Int ?? 1
        switch rawPerf {
        case 0: return 0.4
        case 1: return 0.8
        case 2: return 1.2
        case 3: return 1.8
        default: return 2.5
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
