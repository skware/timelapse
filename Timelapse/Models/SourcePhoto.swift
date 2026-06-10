//
//  SourcePhoto.swift
//  Timelapse
//

import Foundation
import CoreGraphics

/// Un visage détecté dans une photo source, persisté avec son embedding :
/// le matching (quelle personne ? quel score ?) se recalcule au vol contre
/// le prototype courant, sans re-détection.
nonisolated struct AnalyzedFace: Codable, Sendable, Equatable {
    var geometry: ReferenceFaceGeometry
    /// Embedding 512D L2-normalisé (EmbeddingCodec).
    var embedding: Data

    var decodedEmbedding: [Float] { EmbeddingCodec.decode(embedding) }
}

/// Résultat de l'analyse d'une photo source (faite à l'import).
nonisolated struct SourceFaceAnalysis: Codable, Sendable, Equatable {
    /// Tous les visages détectés (vide = aucun visage).
    var faces: [AnalyzedFace]
    /// Ratio largeur/hauteur de l'image (nil sur les analyses antérieures).
    var aspectRatio: CGFloat?
}

/// Photo source sélectionnée pour un montage. Persistée dans les projets
/// TimeFace (JSON via Codable).
nonisolated struct SourcePhoto: Identifiable, Sendable, Codable, Equatable {
    /// PHAsset localIdentifier.
    let id: String
    let creationDate: Date?
    /// Position dans l'ordre manuel (réordonnable dans la liste).
    var selectionIndex: Int
    /// Analyse des visages, calculée à l'import (nil = pas encore analysée).
    var analysis: SourceFaceAnalysis?
    /// Gardée manuellement (tri par swipe) : incluse au montage même sous
    /// les seuils de reconnaissance/centrage.
    var forceInclude: Bool?

    init(
        id: String,
        creationDate: Date?,
        selectionIndex: Int,
        analysis: SourceFaceAnalysis? = nil,
        forceInclude: Bool? = nil
    ) {
        self.id = id
        self.creationDate = creationDate
        self.selectionIndex = selectionIndex
        self.analysis = analysis
        self.forceInclude = forceInclude
    }

    /// Meilleur visage de la photo face à une identité : (visage, similarité).
    func bestMatch(identity: PersonIdentity) -> (face: AnalyzedFace, score: Float)? {
        analysis?.faces
            .map { (face: $0, score: identity.score(for: $0.decodedEmbedding)) }
            .max { $0.score < $1.score }
    }
}

/// Photo source dans laquelle le visage de la personne cible a été reconnu.
/// Les centres d'yeux sont stockés en coordonnées NORMALISÉES [0,1], repère
/// top-left — indépendants de la taille de chargement de l'image.
nonisolated struct MatchedPhoto: Identifiable, Sendable {
    let source: SourcePhoto
    /// Œil gauche anatomique du sujet (à droite à l'écran), normalisé top-left.
    let subjectLeftEye: CGPoint
    /// Œil droit anatomique du sujet (à gauche à l'écran), normalisé top-left.
    let subjectRightEye: CGPoint
    /// Centre de la bouche, normalisé top-left (pour le morphing).
    var mouthCenter: CGPoint?
    /// Similarité cosinus avec le prototype de la personne.
    let score: Float

    var id: String { source.id }

    init(
        source: SourcePhoto,
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        mouthCenter: CGPoint? = nil,
        score: Float
    ) {
        self.source = source
        self.subjectLeftEye = subjectLeftEye
        self.subjectRightEye = subjectRightEye
        self.mouthCenter = mouthCenter
        self.score = score
    }
}

/// Photo source écartée du montage, avec la raison.
nonisolated struct SkippedPhoto: Identifiable, Sendable {
    enum Reason: Sendable {
        case loadFailed
        case noFaceDetected
        case noMatch(bestScore: Float)
        case offCenter(score: Double)

        var label: String {
            switch self {
            case .loadFailed: "Chargement impossible"
            case .noFaceDetected: "Aucun visage détecté"
            case .noMatch(let score): "Personne non reconnue (score \(String(format: "%.2f", score)))"
            case .offCenter(let score): "Visage trop décentré (\(Int((score * 100).rounded())) %)"
            }
        }
    }

    let id: String
    let reason: Reason
}
