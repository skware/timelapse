//
//  MontageSettings.swift
//  Timelapse
//

import Foundation
import CoreGraphics

/// Réglages d'un montage. Reprend les paramètres du pipeline Python
/// (fps, ordre, closeness/zoom progressif, taille de sortie).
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
    /// Position des yeux dans la frame en mode cadrage fixe (équivalent
    /// desired_left_eye_percs, 0.2–0.49). Petit = visage grand (cadrage
    /// serré), grand = visage petit / image entière visible (cadrage large).
    /// 0.40 ≈ image quasi entière, 0.49 ≈ visage lointain.
    var eyePercentage: CGFloat = 0.45
    /// Zoom progressif (défaut) : interpole eyePercentage de zoomStart à
    /// zoomEnd sur la durée (start_closeness → end_closeness du script
    /// Python). Le script affiche 0.40→0.49 par défaut mais le GIF d'origine
    /// a été rendu sur une plage plus douce (~0.40→0.45) — à 0.49 l'image
    /// devient minuscule (yeux à 2 % de la largeur).
    var progressiveZoom: Bool = true
    var zoomStart: CGFloat = 0.40
    var zoomEnd: CGFloat = 0.45
    /// Seuil de similarité cosinus pour considérer un visage comme la personne cible.
    var matchThreshold: Float = 0.45
    /// Cadrage copié d'une photo modèle (prioritaire sur eyePercentage/zoom).
    var referenceFraming: ReferenceFraming? = nil
    /// Fondu enchaîné entre les photos (optionnel ; Bool? pour rester
    /// décodable avec les réglages persistés antérieurs).
    var crossfade: Bool? = nil

    var isCrossfadeEnabled: Bool { crossfade ?? false }
    /// Part du temps de chaque photo passée en transition.
    static let crossfadeRatio: Double = 0.4

    /// eyePercentage effectif pour la frame `index` sur `total`.
    func eyePercentage(frameIndex: Int, totalFrames: Int) -> CGFloat {
        guard progressiveZoom, totalFrames > 1 else { return eyePercentage }
        let t = CGFloat(frameIndex) / CGFloat(totalFrames - 1)
        return zoomStart + (zoomEnd - zoomStart) * t
    }

    /// Cibles de cadrage de la frame `index` : distance inter-yeux et centre
    /// des yeux, en fractions du côté de la frame.
    func framing(frameIndex: Int, totalFrames: Int) -> FrameFraming {
        if let reference = referenceFraming {
            return FrameFraming(
                eyeDistancePerc: min(max(reference.eyeDistance, 0.02), 0.9),
                centerXPerc: min(max(reference.center.x, 0.1), 0.9),
                centerYPerc: min(max(reference.center.y, 0.1), 0.9)
            )
        }
        let perc = eyePercentage(frameIndex: frameIndex, totalFrames: totalFrames)
        return FrameFraming(eyeDistancePerc: 1 - 2 * perc, centerXPerc: 0.5, centerYPerc: perc)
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
