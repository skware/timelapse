//
//  MontageExporter.swift
//  Timelapse
//
//  Génération du montage final : frames alignées encodées en streaming
//  (jamais toutes en RAM) vers MP4 (AVAssetWriter) ou GIF (ImageIO).
//

import Foundation
import AVFoundation
import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers

nonisolated enum MontageExportError: Error, LocalizedError {
    case noFrames
    case destinationCreationFailed
    case pixelBufferFailed
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .noFrames: "Aucune photo à monter."
        case .destinationCreationFailed: "Impossible de créer le fichier de sortie."
        case .pixelBufferFailed: "Erreur de rendu d'une frame."
        case .writerFailed(let reason): "Échec de l'encodage vidéo : \(reason)"
        }
    }
}

actor MontageExporter {
    static let shared = MontageExporter()

    /// Côté maximal des frames GIF (256 couleurs, fichiers vite énormes).
    static let gifMaxSide: CGFloat = 600
    /// Côté des vignettes de la preview animée.
    static let previewSide: CGFloat = 240

    struct Output: Sendable {
        let url: URL
        let previewFrames: [UIImage]
    }

    /// Exporte les frames (déjà ordonnées) selon les réglages.
    func export(
        frames: [MatchedPhoto],
        settings: MontageSettings,
        imageProvider: SourceImageProvider? = nil,
        progress: @MainActor @Sendable @escaping (Int, Int) -> Void
    ) async throws -> Output {
        guard !frames.isEmpty else { throw MontageExportError.noFrames }

        let side: CGFloat = settings.format == .gif
            ? min(settings.outputSize, Self.gifMaxSide)
            : settings.outputSize
        // H.264 exige des dimensions paires
        let evenSide = CGFloat(Int(side) / 2 * 2)

        let provider = imageProvider ?? PhotoKitImageProvider.make(
            identifiers: frames.map(\.source.id),
            maxPixelSize: FaceProcessingPipeline.maxPixelSize
        )
        let directory = FileManager.default.temporaryDirectory
        let fileName = "Timelapse-\(UUID().uuidString).\(settings.format == .gif ? "gif" : "mp4")"
        let url = directory.appendingPathComponent(fileName)

        /// Rend la frame alignée `index` (nil si la photo ne se recharge pas).
        func renderFrame(_ index: Int) async -> CGImage? {
            let matched = frames[index]
            guard let cgImage = await provider(matched.source.id) else { return nil }

            let width = CGFloat(cgImage.width)
            let height = CGFloat(cgImage.height)
            let perc = settings.eyePercentage(frameIndex: index, totalFrames: frames.count)
            let aligned = FaceAlignment.alignedImage(
                CIImage(cgImage: cgImage),
                subjectLeftEye: CGPoint(x: matched.subjectLeftEye.x * width,
                                        y: matched.subjectLeftEye.y * height),
                subjectRightEye: CGPoint(x: matched.subjectRightEye.x * width,
                                         y: matched.subjectRightEye.y * height),
                outputSize: evenSide,
                eyePercentage: perc
            )
            return FrameRenderer.renderCGImage(aligned)
        }

        var previewFrames: [UIImage] = []
        func appendPreview(_ cgImage: CGImage) {
            let scale = Self.previewSide / CGFloat(cgImage.width)
            let target = CGSize(width: Self.previewSide, height: CGFloat(cgImage.height) * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let preview = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                UIImage(cgImage: cgImage).draw(in: CGRect(origin: .zero, size: target))
            }
            previewFrames.append(preview)
        }

        switch settings.format {
        case .gif:
            try await exportGIF(
                to: url, frameCount: frames.count, fps: settings.fps,
                renderFrame: renderFrame,
                onFrame: { appendPreview($0) },
                progress: progress
            )
        case .mp4:
            try await exportMP4(
                to: url, frameCount: frames.count, fps: settings.fps, side: evenSide,
                renderFrame: renderFrame,
                onFrame: { appendPreview($0) },
                progress: progress
            )
        }

        return Output(url: url, previewFrames: previewFrames)
    }

    // MARK: - GIF (ImageIO)

    private func exportGIF(
        to url: URL,
        frameCount: Int,
        fps: Double,
        renderFrame: (Int) async -> CGImage?,
        onFrame: (CGImage) -> Void,
        progress: @MainActor @Sendable (Int, Int) -> Void
    ) async throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.gif.identifier as CFString, frameCount, nil
        ) else { throw MontageExportError.destinationCreationFailed }

        let fileProperties = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]  // boucle infinie
        ] as CFDictionary
        CGImageDestinationSetProperties(destination, fileProperties)

        let frameProperties = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / fps]
        ] as CFDictionary

        for index in 0..<frameCount {
            await progress(index, frameCount)
            guard let cgImage = await renderFrame(index) else { continue }
            CGImageDestinationAddImage(destination, cgImage, frameProperties)
            onFrame(cgImage)
        }
        await progress(frameCount, frameCount)

        guard CGImageDestinationFinalize(destination) else {
            throw MontageExportError.destinationCreationFailed
        }
    }

    // MARK: - MP4 (AVAssetWriter, streaming)

    private func exportMP4(
        to url: URL,
        frameCount: Int,
        fps: Double,
        side: CGFloat,
        renderFrame: (Int) async -> CGImage?,
        onFrame: (CGImage) -> Void,
        progress: @MainActor @Sendable (Int, Int) -> Void
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(side),
            AVVideoHeightKey: Int(side),
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(side),
                kCVPixelBufferHeightKey as String: Int(side),
            ]
        )
        writer.add(input)
        guard writer.startWriting() else {
            throw MontageExportError.writerFailed(writer.error?.localizedDescription ?? "démarrage")
        }
        writer.startSession(atSourceTime: .zero)

        var written = 0
        for index in 0..<frameCount {
            await progress(index, frameCount)
            guard let cgImage = await renderFrame(index) else { continue }

            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(10))
            }
            guard let pool = adaptor.pixelBufferPool else {
                throw MontageExportError.pixelBufferFailed
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw MontageExportError.pixelBufferFailed }

            FrameRenderer.context.render(CIImage(cgImage: cgImage), to: buffer)
            let time = CMTime(seconds: Double(written) / fps, preferredTimescale: 600)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw MontageExportError.writerFailed(writer.error?.localizedDescription ?? "append")
            }
            written += 1
            onFrame(cgImage)
        }
        await progress(frameCount, frameCount)

        guard written > 0 else { throw MontageExportError.noFrames }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: Double(written) / fps, preferredTimescale: 600))
        await writer.finishWriting()
        if writer.status == .failed {
            throw MontageExportError.writerFailed(writer.error?.localizedDescription ?? "finalisation")
        }
    }
}
