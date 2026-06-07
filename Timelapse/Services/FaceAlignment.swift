//
//  FaceAlignment.swift
//  Timelapse
//
//  Portage exact de generate_aligned_face (photomosaic/emosaic/faces.py),
//  lui-même basé sur imutils.face_utils.FaceAligner :
//  transformation affine (rotation + échelle + translation) qui amène les
//  centres des yeux à des positions fixes dans une frame carrée.
//
//  Convention : les yeux sont ANATOMIQUES (subjectLeftEye = œil gauche du
//  sujet, donc à DROITE à l'écran), comme les landmarks dlib du pipeline
//  Python. Les coordonnées d'entrée sont en pixels, repère top-left (y vers
//  le bas), comme OpenCV.
//

import CoreGraphics
import CoreImage

nonisolated enum FaceAlignment {

    /// Variante carrée : yeux à (perc·S, perc·S) / ((1−perc)·S, perc·S),
    /// comme desired_left_eye_percs=(c, c) du pipeline Python.
    static func transform(
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        outputSize: CGFloat,
        eyePercentage: CGFloat
    ) -> CGAffineTransform {
        transform(
            subjectLeftEye: subjectLeftEye, subjectRightEye: subjectRightEye,
            outputSize: outputSize, eyePercX: eyePercentage, eyePercY: eyePercentage
        )
    }

    /// Variante historique : yeux centrés horizontalement,
    /// percX/percY au sens desired_left_eye_percs du pipeline Python.
    static func transform(
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        outputSize: CGFloat,
        eyePercX: CGFloat,
        eyePercY: CGFloat
    ) -> CGAffineTransform {
        transform(
            subjectLeftEye: subjectLeftEye, subjectRightEye: subjectRightEye,
            outputSize: outputSize,
            framing: FrameFraming(eyeDistancePerc: 1 - 2 * eyePercX, centerXPerc: 0.5, centerYPerc: eyePercY)
        )
    }

    /// Matrice (repère top-left, y vers le bas) équivalente à
    /// cv2.getRotationMatrix2D(eyesCenter, angle, scale) + le décalage imutils,
    /// généralisée à un centre des yeux cible arbitraire (cadrage par photo
    /// de référence). Après application : centre des yeux → (centerX·S,
    /// centerY·S), distance inter-yeux = eyeDistancePerc·S, ligne horizontale
    /// (œil gauche anatomique à droite).
    static func transform(
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        outputSize: CGFloat,
        framing: FrameFraming
    ) -> CGAffineTransform {
        let dX = subjectRightEye.x - subjectLeftEye.x
        let dY = subjectRightEye.y - subjectLeftEye.y
        // dlib : degrees(atan2(dY, dX)) - 180 — ici en radians
        let angle = atan2(dY, dX) - .pi
        let eyeDistance = hypot(dX, dY)

        let eyesCenter = CGPoint(
            x: (subjectLeftEye.x + subjectRightEye.x) / 2,
            y: (subjectLeftEye.y + subjectRightEye.y) / 2
        )

        let desiredDistance = framing.eyeDistancePerc * outputSize
        let scale = desiredDistance / eyeDistance

        let alpha = scale * cos(angle)
        let beta = scale * sin(angle)

        // cv2.getRotationMatrix2D : tx0/ty0 ramènent eyesCenter sur lui-même,
        // puis translation du centre des yeux vers la cible.
        var tx = (1 - alpha) * eyesCenter.x - beta * eyesCenter.y
        var ty = beta * eyesCenter.x + (1 - alpha) * eyesCenter.y
        tx += outputSize * framing.centerXPerc - eyesCenter.x
        ty += outputSize * framing.centerYPerc - eyesCenter.y

        // cv2 (y-down) : row0 = [α, β], row1 = [−β, α]
        // CGAffineTransform : x' = a·x + c·y + tx ; y' = b·x + d·y + ty
        return CGAffineTransform(a: alpha, b: -beta, c: beta, d: alpha, tx: tx, ty: ty)
    }

    /// Applique l'alignement à une CIImage (repère Core Image : origine en BAS
    /// à gauche) et retourne la frame carrée outputSize×outputSize, fond noir.
    /// La matrice étant exprimée en repère top-left, on la conjugue avec un
    /// flip vertical en entrée (hauteur image) et en sortie (outputSize).
    static func alignedImage(
        _ image: CIImage,
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        outputSize: CGFloat,
        eyePercX: CGFloat,
        eyePercY: CGFloat
    ) -> CIImage {
        alignedImage(
            image,
            subjectLeftEye: subjectLeftEye, subjectRightEye: subjectRightEye,
            outputSize: outputSize,
            framing: FrameFraming(eyeDistancePerc: 1 - 2 * eyePercX, centerXPerc: 0.5, centerYPerc: eyePercY)
        )
    }

    /// Variante générale : cibles de cadrage arbitraires (FrameFraming).
    static func alignedImage(
        _ image: CIImage,
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        outputSize: CGFloat,
        framing: FrameFraming
    ) -> CIImage {
        let matrix = transform(
            subjectLeftEye: subjectLeftEye,
            subjectRightEye: subjectRightEye,
            outputSize: outputSize,
            framing: framing
        )
        let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: image.extent.height)
        let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: outputSize)
        let total = flipIn.concatenating(matrix).concatenating(flipOut)

        let frame = CGRect(x: 0, y: 0, width: outputSize, height: outputSize)
        let background = CIImage(color: .black).cropped(to: frame)
        return image
            .transformed(by: total, highQualityDownsample: true)
            .composited(over: background)
            .cropped(to: frame)
    }

    /// Variante carrée (yeux à perc/perc), cf. transform(eyePercentage:).
    static func alignedImage(
        _ image: CIImage,
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        outputSize: CGFloat,
        eyePercentage: CGFloat
    ) -> CIImage {
        alignedImage(
            image,
            subjectLeftEye: subjectLeftEye, subjectRightEye: subjectRightEye,
            outputSize: outputSize, eyePercX: eyePercentage, eyePercY: eyePercentage
        )
    }
}

/// Rendu des frames alignées via un CIContext partagé (thread-safe).
nonisolated enum FrameRenderer {
    static let context = CIContext()

    static func renderCGImage(_ image: CIImage) -> CGImage? {
        context.createCGImage(image, from: image.extent)
    }
}
