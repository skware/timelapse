//
//  FaceEmbeddingService.swift
//  Timelapse
//
//  Embedding d'identité 512D via EdgeFace-XS (CoreML).
//  Remplace dlib_face_recognition_resnet_model_v1 du pipeline Python.
//
//  Le modèle attend un crop de visage aligné 112×112, yeux placés selon le
//  template ArcFace (≈ x 0.34/0.66, y 0.46) — on réutilise FaceAlignment.
//

import CoreML
import CoreImage
import CoreVideo

nonisolated enum FaceEmbeddingError: Error {
    case modelNotFound
    case pixelBufferCreationFailed
    case unexpectedOutput
}

actor FaceEmbeddingService {
    static let shared = FaceEmbeddingService()

    /// Côté du crop d'entrée du modèle.
    static let inputSize: CGFloat = 112
    /// Position des yeux pour le crop d'embedding (template ArcFace).
    static let eyePercX: CGFloat = 0.34
    static let eyePercY: CGFloat = 0.46

    private var model: MLModel?

    /// Chargé une fois (coûteux) ; première inférence plus lente (warm-up ANE).
    /// MLModel directement plutôt que la classe générée `EdgeFace` : le code
    /// généré hérite de l'isolation MainActor par défaut du module, alors que
    /// l'API du framework CoreML est nonisolated — utilisable depuis cet actor.
    private func loadedModel() throws -> MLModel {
        if let model { return model }
        guard let url = Bundle.main.url(forResource: "EdgeFace", withExtension: "mlmodelc") else {
            throw FaceEmbeddingError.modelNotFound
        }
        let configuration = MLModelConfiguration()
        #if targetEnvironment(simulator)
        // Le GPU virtuel du simulateur produit des sorties nulles → CPU.
        configuration.computeUnits = .cpuOnly
        #else
        configuration.computeUnits = .all
        #endif
        let loaded = try MLModel(contentsOf: url, configuration: configuration)
        model = loaded
        return loaded
    }

    /// Décalages de jitter (fractions de la distance inter-yeux) — équivalent
    /// déterministe du num_embedding_jitters=5 du pipeline Python : moyenne
    /// d'embeddings sur de petites perturbations du placement des yeux.
    private static let jitterOffsets: [(CGFloat, CGFloat)] = [
        (0, 0), (0.02, 0), (-0.02, 0), (0, 0.02), (0, -0.02),
    ]

    /// Embedding L2-normalisé du visage `face` détecté dans `image` (orientée .up).
    func embedding(for face: DetectedFace, in image: CIImage) throws -> [Float] {
        let eyeDistance = hypot(
            face.subjectLeftEye.x - face.subjectRightEye.x,
            face.subjectLeftEye.y - face.subjectRightEye.y
        )

        var sum: [Float]?
        for (dx, dy) in Self.jitterOffsets {
            let offset = CGPoint(x: dx * eyeDistance, y: dy * eyeDistance)
            let aligned = FaceAlignment.alignedImage(
                image,
                subjectLeftEye: CGPoint(x: face.subjectLeftEye.x + offset.x,
                                        y: face.subjectLeftEye.y + offset.y),
                subjectRightEye: CGPoint(x: face.subjectRightEye.x + offset.x,
                                         y: face.subjectRightEye.y + offset.y),
                outputSize: Self.inputSize,
                eyePercX: Self.eyePercX,
                eyePercY: Self.eyePercY
            )
            let values = try singleEmbedding(of: aligned)
            if var current = sum {
                for index in 0..<min(current.count, values.count) {
                    current[index] += values[index]
                }
                sum = current
            } else {
                sum = values
            }
        }
        guard let sum else { throw FaceEmbeddingError.unexpectedOutput }
        return EmbeddingCodec.l2Normalized(sum)
    }

    private func singleEmbedding(of aligned: CIImage) throws -> [Float] {
        guard let buffer = Self.makePixelBuffer(from: aligned, side: Int(Self.inputSize)) else {
            throw FaceEmbeddingError.pixelBufferCreationFailed
        }
        let input = try MLDictionaryFeatureProvider(
            dictionary: ["face": MLFeatureValue(pixelBuffer: buffer)]
        )
        let output = try loadedModel().prediction(from: input)
        guard let array = output.featureValue(for: "embedding")?.multiArrayValue,
              array.count > 0 else {
            throw FaceEmbeddingError.unexpectedOutput
        }

        var values = [Float](repeating: 0, count: array.count)
        for index in 0..<array.count {
            values[index] = array[index].floatValue
        }
        return EmbeddingCodec.l2Normalized(values)
    }

    static func makePixelBuffer(from image: CIImage, side: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ] as CFDictionary
        CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, attributes, &buffer)
        guard let buffer else { return nil }
        FrameRenderer.context.render(image, to: buffer)
        return buffer
    }
}
