//
//  MontageSettings.swift
//  Timelapse
//

import Foundation
import CoreGraphics

/// Réglages d'un montage. Reprend les paramètres du pipeline Python
/// (fps, ordre, closeness/cadrage, taille de sortie).
nonisolated struct MontageSettings: Sendable, Equatable, Codable {
    enum Order: String, CaseIterable, Sendable, Codable {
        case selection      // ordre de la liste (manuel)
        case chronological  // par date de prise de vue
        case optimized      // minimise les sauts de pose entre frames
    }

    enum ExportFormat: String, CaseIterable, Sendable, Codable {
        case mp4
        case gif
    }

    /// Images par seconde du montage.
    var fps: Double = 4
    var order: Order = .chronological
    var format: ExportFormat = .mp4
    /// Côté (px) des frames carrées de sortie.
    var outputSize: CGFloat = 800
    /// Position des yeux dans la frame (équivalent desired_left_eye_percs,
    /// 0.2–0.49). Petit = visage grand (cadrage serré), grand = visage petit
    /// / image entière visible (cadrage large). 0.40 ≈ image quasi entière.
    var eyePercentage: CGFloat = 0.42
    /// Seuil de similarité cosinus pour considérer un visage comme la personne cible.
    var matchThreshold: Float = 0.45
    /// Centrage minimum du visage dans la photo (0 = désactivé) : les photos
    /// au visage trop excentré sont écartées (bords noirs après alignement).
    var minCentering: Double? = nil

    var effectiveMinCentering: Double { minCentering ?? 0 }
    /// Cadrage copié d'une photo modèle (prioritaire sur eyePercentage/zoom).
    var referenceFraming: ReferenceFraming? = nil
    /// Transition entre les photos.
    enum Transition: String, CaseIterable, Sendable, Codable {
        case none       // coupe franche (effet d'origine)
        case crossfade  // fondu simple
        case morph      // fondu + déformation du visage de A vers B
    }

    /// nil = jamais choisi (compat : retombe sur l'ancien toggle crossfade).
    var transition: Transition? = nil
    /// Ancien réglage (conservé pour décoder les TimeFaces antérieurs).
    var crossfade: Bool? = nil

    var effectiveTransition: Transition {
        transition ?? ((crossfade ?? false) ? .crossfade : .none)
    }

    var isCrossfadeEnabled: Bool { effectiveTransition != .none }
    /// Part du temps de chaque photo passée en transition.
    static let crossfadeRatio: Double = 0.4

    /// Cibles de cadrage des frames : distance inter-yeux et centre des
    /// yeux, en fractions du côté de la frame.
    var framing: FrameFraming {
        if let reference = referenceFraming {
            return FrameFraming(
                eyeDistancePerc: min(max(reference.eyeDistance, 0.02), 0.9),
                centerXPerc: min(max(reference.center.x, 0.1), 0.9),
                centerYPerc: min(max(reference.center.y, 0.1), 0.9)
            )
        }
        return FrameFraming(eyeDistancePerc: 1 - 2 * eyePercentage, centerXPerc: 0.5, centerYPerc: eyePercentage)
    }
}

/// Cibles de cadrage d'une frame (fractions du côté de la frame carrée).
nonisolated struct FrameFraming: Sendable, Equatable {
    var eyeDistancePerc: CGFloat
    var centerXPerc: CGFloat
    var centerYPerc: CGFloat
}

/// Cadrage extrait d'une photo modèle : le montage place le visage de
/// chaque photo là où il se trouve dans la photo modèle.
nonisolated struct ReferenceFraming: Codable, Sendable, Equatable {
    /// Photo source d'origine (pour l'indiquer dans l'UI).
    var sourceID: String
    /// Centre des yeux normalisé (x/largeur, y/hauteur).
    var center: CGPoint
    /// Distance inter-yeux relative au petit côté de l'image.
    var eyeDistance: CGFloat

    init(sourceID: String, center: CGPoint, eyeDistance: CGFloat) {
        self.sourceID = sourceID
        self.center = center
        self.eyeDistance = eyeDistance
    }

    /// Calcule le cadrage du meilleur visage d'une photo source analysée.
    init?(source: SourcePhoto, identity: PersonIdentity) {
        guard let best = source.bestMatch(identity: identity) else { return nil }
        let geometry = best.face.geometry
        let left = geometry.subjectLeftEye
        let right = geometry.subjectRightEye
        // dx est normalisé par la largeur, dy par la hauteur : le ratio
        // de l'image permet de revenir à une distance relative au petit côté.
        let ratio = source.analysis?.aspectRatio ?? 1
        let dx = left.x - right.x
        let dy = left.y - right.y
        let distance = ratio >= 1
            ? ((dx * ratio) * (dx * ratio) + dy * dy).squareRoot()
            : (dx * dx + (dy / ratio) * (dy / ratio)).squareRoot()

        self.sourceID = source.id
        self.center = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
        self.eyeDistance = distance
    }
}
