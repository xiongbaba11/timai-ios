import Foundation
import Vision
import CoreGraphics
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

/// Fully offline Apple Vision OCR engine (iOS 15.4 compatible).
/// Note: intentionally avoids `automaticallyDetectsLanguage` (iOS 16+ only).
public enum VisionOCRService {
    public struct OCRResult {
        public let text: String
        public let lineCount: Int
    }

    public static func recognizeText(
        cgImage: CGImage,
        normalizedCropRect: CGRect? = nil,
        orientation: CGImagePropertyOrientation = .up,
        accurate: Bool = true,
        usesCPUOnly: Bool = false
    ) throws -> OCRResult {
        let targetImage: CGImage
        if let crop = normalizedCropRect {
            let clamped = crop.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if !clamped.isNull && clamped.width > 0.02 && clamped.height > 0.02 {
                let pixelRect = CGRect(
                    x: clamped.origin.x * CGFloat(cgImage.width),
                    y: clamped.origin.y * CGFloat(cgImage.height),
                    width: clamped.width * CGFloat(cgImage.width),
                    height: clamped.height * CGFloat(cgImage.height)
                ).integral
                targetImage = cgImage.cropping(to: pixelRect) ?? cgImage
            } else {
                targetImage = cgImage
            }
        } else {
            targetImage = cgImage
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = accurate ? .accurate : .fast
        request.usesLanguageCorrection = true
        request.usesCPUOnly = usesCPUOnly
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.minimumTextHeight = 0.012

        let handler = VNImageRequestHandler(cgImage: targetImage, orientation: orientation, options: [:])
        try handler.perform([request])

        let observations = request.results ?? []
        let lines = observations.compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return OCRResult(text: lines.joined(separator: "\n"), lineCount: lines.count)
    }

    public static func recognizeText(
        imageData: Data,
        normalizedCropRect: CGRect? = nil,
        maxDimension: CGFloat = 1600,
        accurate: Bool = true,
        usesCPUOnly: Bool = false
    ) throws -> OCRResult {
        guard let cgImage = downscaledCGImage(from: imageData, maxDimension: maxDimension) else {
            return OCRResult(text: "", lineCount: 0)
        }
        return try recognizeText(cgImage: cgImage, normalizedCropRect: normalizedCropRect, orientation: .up, accurate: accurate, usesCPUOnly: usesCPUOnly)
    }

    /// Memory-safe ImageIO thumbnail decode (critical for SiriKit / ReplayKit extension RAM limits).
    public static func downscaledCGImage(from data: Data, maxDimension: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
    }
}
