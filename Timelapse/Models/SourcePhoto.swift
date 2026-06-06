//
//  SourcePhoto.swift
//  Timelapse
//

import Foundation
import CoreGraphics

/// Photo source sélectionnée pour un montage. Persistée dans les projets
/// TimeFace (JSON via Codable).
nonisolated struct SourcePhoto: Identifiable, Sendable, Codable, Equatable {
    /// PHAsset localIdentifier.
    let id: String
    let creationDate: Date?
    /// Position dans l'ordre de sélection (fallback de tri si pas de date).
    let selectionIndex: Int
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
    /// Similarité cosinus avec le prototype de la personne.
    let score: Float

    var id: String { source.id }
}

/// Photo source écartée du montage, avec la raison.
nonisolated struct SkippedPhoto: Identifiable, Sendable {
    enum Reason: Sendable {
        case loadFailed
        case noFaceDetected
        case noMatch(bestScore: Float)

        var label: String {
            switch self {
            case .loadFailed: "Chargement impossible"
            case .noFaceDetected: "Aucun visage détecté"
            case .noMatch(let score): "Personne non reconnue (score \(String(format: "%.2f", score)))"
            }
        }
    }

    let id: String
    let reason: Reason
}
