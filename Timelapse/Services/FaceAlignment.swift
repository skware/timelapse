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

    /// Matrice (repère top-left, y vers le bas) équivalente à
    /// cv2.getRotationMatrix2D(eyesCenter, angle, scale) + le décalage imutils.
    /// Après application : œil droit du sujet → (percX·S, percY·S),
    /// œil gauche du sujet → ((1−percX)·S, percY·S), ligne des yeux horizontale.
    static func transform(
        subjectLeftEye: CGPoint,
        subjectRightEye: CGPoint,
        outputSize: CGFloat,
        eyePercX: CGFloat,
        eyePercY: CGFloat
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

        // desired_dist = (desired_right_eye_x_perc - desired_left_eye_perc) * size
        let desiredDistance = (1 - 2 * eyePercX) * outputSize
        let scale = desiredDistance / eyeDistance

        let alpha = scale * cos(angle)
        let beta = scale * sin(angle)

        // cv2.getRotationMatrix2D : tx0/ty0 ramènent eyesCenter sur lui-même,
        // puis imutils translate eyesCenter vers (S/2, percY·S).
        var tx = (1 - alpha) * eyesCenter.x - beta * eyesCenter.y
        var ty = beta * eyesCenter.x + (1 - alpha) * eyesCenter.y
        tx += outputSize * 0.5 - eyesCenter.x
        ty += outputSize * eyePercY - eyesCenter.y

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
        let matrix = transform(
            subjectLeftEye: subjectLeftEye,
            subjectRightEye: subjectRightEye,
            outputSize: outputSize,
            eyePercX: eyePercX,
            eyePercY: eyePercY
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
