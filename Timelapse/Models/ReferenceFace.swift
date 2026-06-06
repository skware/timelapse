//
//  ReferenceFace.swift
//  Timelapse
//

import Foundation
import SwiftData
import CoreGraphics

/// Géométrie du visage détecté dans une photo de référence — coordonnées
/// NORMALISÉES [0,1], repère top-left (valables pour l'image stockée comme
/// pour sa vignette, qui partagent le même cadrage).
nonisolated struct ReferenceFaceGeometry: Codable, Sendable, Equatable {
    var boundingBox: CGRect
    var subjectLeftEye: CGPoint
    var subjectRightEye: CGPoint
}

/// Une photo de référence d'une personne. On stocke une copie JPEG réduite
/// (indépendante des permissions photothèque) + une vignette pour l'UI,
/// et l'embedding 512D du visage une fois calculé.
@Model
final class ReferenceFace {
    var id: UUID
    var addedAt: Date
    /// Identifiant PHAsset si disponible (sélection via la photothèque).
    var assetLocalIdentifier: String?
    /// JPEG réduit (côté long ≤ 1280 px), orienté .up — sert au calcul d'embedding.
    @Attribute(.externalStorage) var imageData: Data?
    /// Petite vignette JPEG pour l'affichage en grille.
    @Attribute(.externalStorage) var thumbnailData: Data?
    /// Embedding 512D L2-normalisé du visage (EmbeddingCodec), nil tant que non calculé.
    var embedding: Data?
    /// Géométrie du visage détecté (ReferenceFaceGeometry en JSON), pour
    /// visualiser la position du visage utilisé.
    var faceGeometryData: Data?
    var person: Person?

    var faceGeometry: ReferenceFaceGeometry? {
        get {
            guard let faceGeometryData else { return nil }
            return try? JSONDecoder().decode(ReferenceFaceGeometry.self, from: faceGeometryData)
        }
        set {
            faceGeometryData = newValue.flatMap { try? JSONEncoder().encode($0) }
        }
    }

    init(assetLocalIdentifier: String? = nil, imageData: Data? = nil, thumbnailData: Data? = nil) {
        self.id = UUID()
        self.addedAt = Date()
        self.assetLocalIdentifier = assetLocalIdentifier
        self.imageData = imageData
        self.thumbnailData = thumbnailData
    }
}
