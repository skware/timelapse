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
        case selection      // ordre de sélection ("tel quel")
        case chronological  // par date de prise de vue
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

    /// eyePercentage effectif pour la frame `index` sur `total`.
    func eyePercentage(frameIndex: Int, totalFrames: Int) -> CGFloat {
        guard progressiveZoom, totalFrames > 1 else { return eyePercentage }
        let t = CGFloat(frameIndex) / CGFloat(totalFrames - 1)
        return zoomStart + (zoomEnd - zoomStart) * t
    }
}
