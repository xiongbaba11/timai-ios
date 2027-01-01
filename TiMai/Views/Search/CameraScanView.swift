import SwiftUI
import AVFoundation
import UIKit

struct CameraScanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: SettingsStore

    @StateObject private var camera = LiveCameraModel()
    @State private var cropCenter = CGPoint(x: 0.5, y: 0.36)
    @State private var cropSize = CGSize(width: 0.86, height: 0.22)
    @State private var dragStartCenter: CGPoint?
    @State private var pinchStartSize: CGSize?
    @State private var isLocked = false
    @State private var torchOn = false
    @State private var scanLineProgress: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                if camera.authorizationDenied {
                    VStack(spacing: 14) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 40))
                            .foregroundColor(.white.opacity(0.8))
                        Text("需要相机权限以实时扫描题目")
                            .font(.headline)
                            .foregroundColor(.white)
                        Button("打开系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("关闭") { dismiss() }
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .padding()
                } else {
                    CameraPreviewRepresentable(session: camera.session)
                        .ignoresSafeArea()

                    // Dimmed mask with transparent resizable scan window
                    let boxRect = CGRect(
                        x: (cropCenter.x - cropSize.width / 2) * geo.size.width,
                        y: (cropCenter.y - cropSize.height / 2) * geo.size.height,
                        width: cropSize.width * geo.size.width,
                        height: cropSize.height * geo.size.height
                    )

                    ScanMaskOverlay(boxRect: boxRect, scanProgress: isLocked ? 0 : scanLineProgress, isLocked: isLocked)
                        .ignoresSafeArea()

                    // Draggable & pinchable crop box gesture handle
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .frame(width: boxRect.width, height: boxRect.height)
                        .position(x: boxRect.midX, y: boxRect.midY)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let start = dragStartCenter ?? cropCenter
                                    dragStartCenter = start
                                    let nx = start.x + value.translation.width / geo.size.width
                                    let ny = start.y + value.translation.height / geo.size.height
                                    cropCenter = CGPoint(
                                        x: min(max(nx, cropSize.width / 2 + 0.02), 1 - cropSize.width / 2 - 0.02),
                                        y: min(max(ny, cropSize.height / 2 + 0.08), 0.72 - cropSize.height / 2)
                                    )
                                    updateNormalizedCrop()
                                }
                                .onEnded { _ in dragStartCenter = nil }
                        )
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { scale in
                                    let start = pinchStartSize ?? cropSize
                                    pinchStartSize = start
                                    cropSize = CGSize(
                                        width: min(max(start.width * scale, 0.35), 0.94),
                                        height: min(max(start.height * scale, 0.10), 0.45)
                                    )
                                    updateNormalizedCrop()
                                }
                                .onEnded { _ in pinchStartSize = nil }
                        )
                }

                // Top controls
                VStack {
                    HStack {
                        Button {
                            camera.stop()
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.body.weight(.semibold))
                                .foregroundColor(.white)
                                .frame(width: 38, height: 38)
                                .background(Color.black.opacity(0.5), in: Circle())
                        }

                        Spacer()

                        Text(isLocked ? "结果已锁定" : "拖动移动 · 双指缩放扫描框")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.45), in: Capsule())

                        Spacer()

                        Button {
                            torchOn.toggle()
                            camera.setTorch(torchOn)
                        } label: {
                            Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                                .font(.body.weight(.semibold))
                                .foregroundColor(torchOn ? .yellow : .white)
                                .frame(width: 38, height: 38)
                                .background(Color.black.opacity(0.5), in: Circle())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                    Spacer()

                    // Bottom match drawer
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                isLocked.toggle()
                                camera.isLocked = isLocked
                                Haptics.light()
                            } label: {
                                Label(isLocked ? "解锁结果" : "锁定结果", systemImage: isLocked ? "lock.fill" : "lock.open")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(isLocked ? .orange : .blue)

                            Button {
                                cropCenter = CGPoint(x: 0.5, y: 0.36)
                                cropSize = CGSize(width: 0.86, height: 0.22)
                                updateNormalizedCrop()
                                Haptics.light()
                            } label: {
                                Label("重置框", systemImage: "arrow.counterclockwise")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)

                            Spacer()

                            Text(appState.scopeSummaryText)
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.75))
                                .lineLimit(1)
                        }

                        if !camera.lastText.isEmpty {
                            Text("识别：\(camera.lastText.replacingOccurrences(of: "\n", with: " "))")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.85))
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if camera.matches.isEmpty {
                            Text(appState.totalIndexedQuestions == 0 ? "暂无题库，请先导入题库" : "将题目置于扫描框内，自动离线识别并匹配答案")
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.75))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                        } else {
                            ScrollView(.vertical, showsIndicators: true) {
                                VStack(spacing: 8) {
                                    ForEach(camera.matches) { match in
                                        QuestionResultCard(match: match, compact: true)
                                    }
                                }
                            }
                            .frame(maxHeight: min(geo.size.height * 0.32, 260))
                        }
                    }
                    .padding(14)
                    .background(Color(.systemBackground).opacity(0.16))
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
            }
        }
        .onAppear {
            updateNormalizedCrop()
            camera.configure(searchProvider: { text in
                appState.search(query: text, limit: settings.scanResultCount)
            }, interval: settings.perfLevel.intervalSeconds)
            camera.start()
            withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: true)) {
                scanLineProgress = 1
            }
        }
        .onDisappear {
            torchOn = false
            camera.setTorch(false)
            camera.stop()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                camera.start()
            } else {
                torchOn = false
                camera.setTorch(false)
                camera.stop()
            }
        }
    }

    private func updateNormalizedCrop() {
        camera.normalizedCropRect = CGRect(
            x: max(0, cropCenter.x - cropSize.width / 2),
            y: max(0, cropCenter.y - cropSize.height / 2),
            width: min(1, cropSize.width),
            height: min(1, cropSize.height)
        )
    }
}

private struct ScanMaskOverlay: View {
    let boxRect: CGRect
    let scanProgress: CGFloat
    let isLocked: Bool

    var body: some View {
        ZStack {
            Path { path in
                path.addRect(UIScreen.main.bounds)
                path.addRoundedRect(in: boxRect, cornerSize: CGSize(width: 14, height: 14))
            }
            .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isLocked ? Color.orange : Color.accentColor, lineWidth: 2.5)
                .frame(width: boxRect.width, height: boxRect.height)
                .position(x: boxRect.midX, y: boxRect.midY)

            if !isLocked {
                Rectangle()
                    .fill(LinearGradient(colors: [.clear, Color.accentColor, .clear], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, boxRect.width - 20), height: 2)
                    .position(x: boxRect.midX, y: boxRect.minY + 12 + scanProgress * max(0, boxRect.height - 24))
            }
        }
        .allowsHitTesting(false)
    }
}

private struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

final class CameraScanStateBox {
    private let lock = NSLock()
    private var _cropRect = CGRect(x: 0.07, y: 0.25, width: 0.86, height: 0.22)
    private var _isLocked = false
    private var _minInterval: TimeInterval = 0.8
    private var _lastRunTime: TimeInterval = 0
    private var _isBusy = false

    var cropRect: CGRect {
        get { lock.lock(); defer { lock.unlock() }; return _cropRect }
        set { lock.lock(); _cropRect = newValue; lock.unlock() }
    }
    var isLocked: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _isLocked }
        set { lock.lock(); _isLocked = newValue; lock.unlock() }
    }
    func setInterval(_ interval: TimeInterval) {
        lock.lock(); _minInterval = max(0.35, interval); lock.unlock()
    }
    func tryBegin(now: TimeInterval) -> CGRect? {
        lock.lock()
        defer { lock.unlock() }
        guard !_isLocked, !_isBusy, now - _lastRunTime >= _minInterval else { return nil }
        _lastRunTime = now
        _isBusy = true
        return _cropRect
    }
    func end() {
        lock.lock(); _isBusy = false; lock.unlock()
    }
}

@MainActor
final class LiveCameraModel: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published var matches: [SearchMatch] = []
    @Published var lastText: String = ""
    @Published var authorizationDenied = false

    private let stateBox = CameraScanStateBox()
    var normalizedCropRect: CGRect {
        get { stateBox.cropRect }
        set { stateBox.cropRect = newValue }
    }
    var isLocked: Bool {
        get { stateBox.isLocked }
        set { stateBox.isLocked = newValue }
    }
    private var searchProvider: ((String) -> [SearchMatch])?
    private let videoQueue = DispatchQueue(label: "io.xiongbaba.timai.camera.video")
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var configured = false

    func configure(searchProvider: @escaping (String) -> [SearchMatch], interval: TimeInterval) {
        self.searchProvider = searchProvider
        stateBox.setInterval(interval)
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            setupAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted { self?.setupAndStart() } else { self?.authorizationDenied = true }
                }
            }
        default:
            authorizationDenied = true
        }
    }

    func stop() {
        videoQueue.async { [weak self] in
            self?.session.stopRunning()
        }
    }

    func setTorch(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        try? device.lockForConfiguration()
        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
    }

    private func setupAndStart() {
        videoQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .hd1280x720
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.setSampleBufferDelegate(self, queue: self.videoQueue)
                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                }
                if let conn = output.connection(with: .video), conn.isVideoOrientationSupported {
                    conn.videoOrientation = .portrait
                }
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }
}

extension LiveCameraModel: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let crop = stateBox.tryBegin(now: CACurrentMediaTime()) else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            stateBox.end()
            return
        }
        defer { stateBox.end() }

        autoreleasepool {
            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }
            guard let ocr = try? VisionOCRService.recognizeText(cgImage: cgImage, normalizedCropRect: crop, orientation: .up, accurate: true),
                  ocr.text.count >= 2 else { return }

            Task { @MainActor in
                guard !self.isLocked else { return }
                self.lastText = ocr.text
                if let provider = self.searchProvider {
                    self.matches = provider(ocr.text)
                }
            }
        }
    }
}
