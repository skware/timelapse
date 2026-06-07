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
    /// Bouche (centre + étendue, normalisés) — absente sur les analyses antérieures.
    var mouthCenter: CGPoint?
    var mouthSize: CGSize?
    /// Yaw Vision en degrés (rotation gauche/droite, 0 = de face) —
    /// absent sur les analyses antérieures.
    var yawDegrees: Double?

    init(
        boundingBox: CGRect,
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        mouthCenter: CGPoint? = nil,
        mouthSize: CGSize? = nil,
        yawDegrees: Double? = nil
    ) {
        self.boundingBox = boundingBox
        self.subjectLeftEye = subjectLeftEye
        self.subjectRightEye = subjectRightEye
        self.mouthCenter = mouthCenter
        self.mouthSize = mouthSize
        self.yawDegrees = yawDegrees
    }

    /// Orientation lisible du visage, dérivée du yaw.
    enum Orientation {
        case frontal
        case threeQuarterLeft, threeQuarterRight
        case profileLeft, profileRight

        var label: String {
            switch self {
            case .frontal: "De face"
            case .threeQuarterLeft: "¾ gauche"
            case .threeQuarterRight: "¾ droite"
            case .profileLeft: "Profil gauche"
            case .profileRight: "Profil droit"
            }
        }
    }

    /// nil si le yaw n'a pas été capturé (anciennes analyses).
    /// Convention Vision : yaw positif = visage tourné vers la gauche de
    /// l'image (sens trigonométrique vu de dessus).
    var orientation: Orientation? {
        guard let yawDegrees else { return nil }
        let magnitude = abs(yawDegrees)
        if magnitude < 12 { return .frontal }
        if magnitude < 50 { return yawDegrees > 0 ? .threeQuarterLeft : .threeQuarterRight }
        return yawDegrees > 0 ? .profileLeft : .profileRight
    }

    /// Inclinaison du visage par rapport à la verticale, en degrés (ligne des
    /// yeux vs horizontale ; positif = penché vers la droite de l'image).
    /// Le ratio l/h de l'image corrige la normalisation par axes.
    func tiltDegrees(imageAspectRatio: CGFloat) -> Double {
        let dx = (subjectLeftEye.x - subjectRightEye.x) * imageAspectRatio
        let dy = subjectLeftEye.y - subjectRightEye.y
        guard dx != 0 || dy != 0 else { return 0 }
        return Double(atan2(dy, dx)) * 180 / .pi
    }
}

/// Une photo de référence d'une personne. On stocke une copie JPEG réduite
/// (indépendante des permissions photothèque) + une vignette pour l'UI,
/// et l'embedding 512D du visage une fois calculé.
@Model
final class ReferenceFace {
    var id: UUID
    var addedAt: Date
    /// Date de PRISE DE VUE (EXIF ou PHAsset) — nil si introuvable.
    var captureDate: Date?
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

    init(
        assetLocalIdentifier: String? = nil,
        imageData: Data? = nil,
        thumbnailData: Data? = nil,
        captureDate: Date? = nil
    ) {
        self.id = UUID()
        self.addedAt = Date()
        self.captureDate = captureDate
        self.assetLocalIdentifier = assetLocalIdentifier
        self.imageData = imageData
        self.thumbnailData = thumbnailData
    }

    /// Date à afficher : prise de vue si connue, sinon date d'ajout.
    var displayDate: Date { captureDate ?? addedAt }
}
