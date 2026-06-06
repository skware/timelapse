//
//  ReferenceFace.swift
//  Timelapse
//

import Foundation
import SwiftData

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
    var person: Person?

    init(assetLocalIdentifier: String? = nil, imageData: Data? = nil, thumbnailData: Data? = nil) {
        self.id = UUID()
        self.addedAt = Date()
        self.assetLocalIdentifier = assetLocalIdentifier
        self.imageData = imageData
        self.thumbnailData = thumbnailData
    }
}
