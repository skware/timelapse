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
import CoreImage.CIFilterBuiltins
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

        // Cibles des yeux dans la frame (identiques pour toutes les photos) —
        // points fixes du morphing.
        let framing = settings.framing
        let eyeTargets = (
            left: CGPoint(x: (framing.centerXPerc + framing.eyeDistancePerc / 2) * evenSide,
                          y: framing.centerYPerc * evenSide),
            right: CGPoint(x: (framing.centerXPerc - framing.eyeDistancePerc / 2) * evenSide,
                           y: framing.centerYPerc * evenSide)
        )

        /// Rend la frame alignée `index` (nil si la photo ne se recharge pas),
        /// avec la position de la bouche dans la frame (pour le morphing).
        func renderFrame(_ index: Int) async -> RenderedFrame? {
            let matched = frames[index]
            guard let cgImage = await provider(matched.source.id) else { return nil }

            let width = CGFloat(cgImage.width)
            let height = CGFloat(cgImage.height)
            let subjectLeft = CGPoint(x: matched.subjectLeftEye.x * width,
                                      y: matched.subjectLeftEye.y * height)
            let subjectRight = CGPoint(x: matched.subjectRightEye.x * width,
                                       y: matched.subjectRightEye.y * height)
            let aligned = FaceAlignment.alignedImage(
                CIImage(cgImage: cgImage),
                subjectLeftEye: subjectLeft,
                subjectRightEye: subjectRight,
                outputSize: evenSide,
                framing: framing
            )
            guard let rendered = FrameRenderer.renderCGImage(aligned) else { return nil }

            // bouche → repère de la frame, via la même matrice d'alignement
            let alignMatrix = FaceAlignment.transform(
                subjectLeftEye: subjectLeft,
                subjectRightEye: subjectRight,
                outputSize: evenSide,
                framing: framing
            )
            let mouth = matched.mouthCenter.map {
                CGPoint(x: $0.x * width, y: $0.y * height).applying(alignMatrix)
            }
            return RenderedFrame(cgImage: rendered, mouth: mouth)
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
                transition: settings.effectiveTransition,
                eyeTargets: eyeTargets, side: evenSide,
                renderFrame: renderFrame,
                onFrame: { appendPreview($0) },
                progress: progress
            )
        case .mp4:
            try await exportMP4(
                to: url, frameCount: frames.count, fps: settings.fps, side: evenSide,
                transition: settings.effectiveTransition,
                eyeTargets: eyeTargets,
                renderFrame: renderFrame,
                onFrame: { appendPreview($0) },
                progress: progress
            )
        }

        return Output(url: url, previewFrames: previewFrames)
    }

    /// Frame alignée rendue + position de la bouche dans son repère.
    private struct RenderedFrame {
        let cgImage: CGImage
        let mouth: CGPoint?
        var ciImage: CIImage { CIImage(cgImage: cgImage) }
    }

    /// Frame de transition entre deux frames, selon le style choisi.
    private func transitionFrame(
        from: RenderedFrame,
        to: RenderedFrame,
        time: Double,
        transition: MontageSettings.Transition,
        eyeTargets: (left: CGPoint, right: CGPoint),
        side: CGFloat
    ) -> CIImage {
        switch transition {
        case .morph:
            return MorphTransition.frame(
                from: from.ciImage, fromMouth: from.mouth,
                to: to.ciImage, toMouth: to.mouth,
                eyeTargets: eyeTargets,
                time: CGFloat(time),
                side: side
            )
        default:
            return dissolved(from: from.ciImage, to: to.ciImage, time: time)
        }
    }

    /// Mélange deux frames (CIDissolveTransition), t ∈ [0,1] : 0 = from, 1 = to.
    private func dissolved(from: CIImage, to: CIImage, time: Double) -> CIImage {
        let filter = CIFilter.dissolveTransition()
        filter.inputImage = from
        filter.targetImage = to
        filter.time = Float(time)
        return filter.outputImage?.cropped(to: to.extent) ?? to
    }

    // MARK: - GIF (ImageIO)

    /// Pas de fondu GIF (au-delà, le fichier gonfle pour un gain invisible).
    private static let gifFadeSteps = 4

    private func exportGIF(
        to url: URL,
        frameCount: Int,
        fps: Double,
        transition: MontageSettings.Transition,
        eyeTargets: (left: CGPoint, right: CGPoint),
        side: CGFloat,
        renderFrame: (Int) async -> RenderedFrame?,
        onFrame: (CGImage) -> Void,
        progress: @MainActor @Sendable (Int, Int) -> Void
    ) async throws {
        let hasTransition = transition != .none
        let totalImages = hasTransition
            ? frameCount + max(0, frameCount - 1) * Self.gifFadeSteps
            : frameCount
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.gif.identifier as CFString, totalImages, nil
        ) else { throw MontageExportError.destinationCreationFailed }

        let fileProperties = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]  // boucle infinie
        ] as CFDictionary
        CGImageDestinationSetProperties(destination, fileProperties)

        func add(_ image: CGImage, delay: Double) {
            let properties = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: max(0.02, delay)]
            ] as CFDictionary
            CGImageDestinationAddImage(destination, image, properties)
        }

        let photoDuration = 1.0 / fps
        // délais de transition : ~40 % du temps de la photo, réparti sur 4 pas
        let fadeStepDelay = max(0.02, photoDuration * MontageSettings.crossfadeRatio / Double(Self.gifFadeSteps))
        var previous: RenderedFrame?

        for index in 0..<frameCount {
            await progress(index, frameCount)
            guard let current = await renderFrame(index) else { continue }

            var holdDelay = photoDuration
            if hasTransition, let previous {
                for step in 1...Self.gifFadeSteps {
                    let t = Double(step) / Double(Self.gifFadeSteps + 1)
                    let blended = transitionFrame(
                        from: previous, to: current, time: t,
                        transition: transition, eyeTargets: eyeTargets, side: side
                    )
                    if let blendedCG = FrameRenderer.renderCGImage(blended) {
                        add(blendedCG, delay: fadeStepDelay)
                    }
                }
                holdDelay = max(0.02, photoDuration - Double(Self.gifFadeSteps) * fadeStepDelay)
            }
            add(current.cgImage, delay: holdDelay)
            previous = current
            onFrame(current.cgImage)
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
        transition: MontageSettings.Transition,
        eyeTargets: (left: CGPoint, right: CGPoint),
        renderFrame: (Int) async -> RenderedFrame?,
        onFrame: (CGImage) -> Void,
        progress: @MainActor @Sendable (Int, Int) -> Void
    ) async throws {
        let hasTransition = transition != .none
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

        // Sans transition : 1 pas vidéo par photo. Avec : ~30 pas/s vidéo,
        // dont ~40 % du temps de chaque photo en transition (fondu ou
        // morphing) depuis la précédente.
        let stepsPerPhoto = hasTransition ? max(2, Int((30.0 / fps).rounded())) : 1
        let fadeSteps = hasTransition
            ? min(stepsPerPhoto - 1, max(1, Int(Double(stepsPerPhoto) * MontageSettings.crossfadeRatio)))
            : 0
        let stepDuration = 1.0 / (fps * Double(stepsPerPhoto))

        // Synchrone : une fonction locale async capturant writer/input/adaptor
        // (non-Sendable) déclencherait le contrôle de régions de Swift 6 à
        // chaque suspension. L'attente isReadyForMoreMediaData se fait dans
        // la boucle appelante, entre deux appels.
        func appendStep(_ image: CIImage, stepIndex: Int) throws {
            guard let pool = adaptor.pixelBufferPool else {
                throw MontageExportError.pixelBufferFailed
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw MontageExportError.pixelBufferFailed }
            FrameRenderer.context.render(image, to: buffer)
            let time = CMTime(seconds: Double(stepIndex) * stepDuration, preferredTimescale: 600)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw MontageExportError.writerFailed(writer.error?.localizedDescription ?? "append")
            }
        }

        var stepIndex = 0
        var photosWritten = 0
        var previous: RenderedFrame?
        for index in 0..<frameCount {
            await progress(index, frameCount)
            guard let current = await renderFrame(index) else { continue }

            for step in 0..<stepsPerPhoto {
                let image: CIImage
                if step < fadeSteps, let previous {
                    let t = Double(step + 1) / Double(fadeSteps + 1)
                    image = transitionFrame(
                        from: previous, to: current, time: t,
                        transition: transition, eyeTargets: eyeTargets, side: side
                    )
                } else {
                    image = current.ciImage
                }
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(10))
                }
                try appendStep(image, stepIndex: stepIndex)
                stepIndex += 1
            }
            previous = current
            photosWritten += 1
            onFrame(current.cgImage)
        }
        await progress(frameCount, frameCount)

        guard photosWritten > 0 else { throw MontageExportError.noFrames }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: Double(stepIndex) * stepDuration, preferredTimescale: 600))
        await writer.finishWriting()
        if writer.status == .failed {
            throw MontageExportError.writerFailed(writer.error?.localizedDescription ?? "finalisation")
        }
    }
}
