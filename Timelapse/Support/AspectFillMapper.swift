//
//  AspectFillMapper.swift
//  Timelapse
//
//  Mappe des coordonnées normalisées d'une image vers son affichage en
//  aspect-fill (l'image déborde du conteneur et est rognée au centre).
//

import CoreGraphics

nonisolated enum AspectFillMapper {

    /// Cadre (dans le repère du conteneur) occupé par l'image affichée en
    /// aspect-fill — déborde du conteneur sur un axe, centré.
    static func imageFrame(imageSize: CGSize, containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = max(containerSize.width / imageSize.width,
                        containerSize.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(
            x: (containerSize.width - width) / 2,
            y: (containerSize.height - height) / 2,
            width: width,
            height: height
        )
    }

    /// Convertit un rectangle normalisé [0,1] (repère image top-left) en
    /// rectangle dans le repère du conteneur.
    static func mapRect(_ normalized: CGRect, imageSize: CGSize, containerSize: CGSize) -> CGRect {
        let frame = imageFrame(imageSize: imageSize, containerSize: containerSize)
        return CGRect(
            x: frame.minX + normalized.minX * frame.width,
            y: frame.minY + normalized.minY * frame.height,
            width: normalized.width * frame.width,
            height: normalized.height * frame.height
        )
    }
}
