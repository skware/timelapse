//
//  FaceAlignmentTests.swift
//  TimelapseTests
//
//  Test pivot du portage de generate_aligned_face : après transformation,
//  les yeux doivent atterrir exactement aux positions cibles.
//

import Testing
import CoreGraphics
import CoreImage
@testable import Timelapse

struct FaceAlignmentTests {

    /// Yeux horizontaux, pas de rotation : positions cibles exactes.
    @Test func horizontalEyesLandAtTargets() {
        let size: CGFloat = 1000
        let perc: CGFloat = 0.45
        // Anatomique : œil gauche du sujet à DROITE à l'écran (x plus grand)
        let subjectLeft = CGPoint(x: 200, y: 200)
        let subjectRight = CGPoint(x: 100, y: 200)

        let m = FaceAlignment.transform(
            subjectLeftEye: subjectLeft, subjectRightEye: subjectRight,
            outputSize: size, eyePercentage: perc
        )
        let left = subjectLeft.applying(m)
        let right = subjectRight.applying(m)

        #expect(abs(right.x - perc * size) < 0.5)          // 450
        #expect(abs(right.y - perc * size) < 0.5)          // 450
        #expect(abs(left.x - (1 - perc) * size) < 0.5)     // 550
        #expect(abs(left.y - perc * size) < 0.5)           // 450
    }

    /// Yeux inclinés : la rotation doit les ramener horizontaux, aux cibles.
    @Test func tiltedEyesAreRotatedToTargets() {
        let size: CGFloat = 1000
        let perc: CGFloat = 0.45
        let subjectLeft = CGPoint(x: 620, y: 380)
        let subjectRight = CGPoint(x: 420, y: 340)

        let m = FaceAlignment.transform(
            subjectLeftEye: subjectLeft, subjectRightEye: subjectRight,
            outputSize: size, eyePercentage: perc
        )
        let left = subjectLeft.applying(m)
        let right = subjectRight.applying(m)

        #expect(abs(right.x - 450) < 0.5)
        #expect(abs(right.y - 450) < 0.5)
        #expect(abs(left.x - 550) < 0.5)
        #expect(abs(left.y - 450) < 0.5)
        // Ligne des yeux horizontale
        #expect(abs(left.y - right.y) < 0.5)
    }

    /// La distance inter-yeux de sortie suit le réglage eyePercentage,
    /// quel que soit l'écart d'entrée (vérifie l'échelle).
    @Test(arguments: [0.40, 0.45, 0.49] as [CGFloat])
    func scaleMatchesEyePercentage(perc: CGFloat) {
        let size: CGFloat = 800
        let subjectLeft = CGPoint(x: 900, y: 410)
        let subjectRight = CGPoint(x: 300, y: 390)

        let m = FaceAlignment.transform(
            subjectLeftEye: subjectLeft, subjectRightEye: subjectRight,
            outputSize: size, eyePercentage: perc
        )
        let left = subjectLeft.applying(m)
        let right = subjectRight.applying(m)
        let distance = hypot(left.x - right.x, left.y - right.y)

        #expect(abs(distance - (1 - 2 * perc) * size) < 0.5)
    }

    /// Cadrage généralisé (photo de référence) : centre des yeux et distance
    /// inter-yeux atterrissent à des cibles arbitraires, décentrées.
    @Test func framingTargetsArbitraryCenter() {
        let size: CGFloat = 1000
        let framing = FrameFraming(eyeDistancePerc: 0.25, centerXPerc: 0.32, centerYPerc: 0.61)
        let subjectLeft = CGPoint(x: 700, y: 420)
        let subjectRight = CGPoint(x: 480, y: 380)

        let m = FaceAlignment.transform(
            subjectLeftEye: subjectLeft, subjectRightEye: subjectRight,
            outputSize: size, framing: framing
        )
        let left = subjectLeft.applying(m)
        let right = subjectRight.applying(m)
        let center = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)

        #expect(abs(center.x - 0.32 * size) < 0.5)
        #expect(abs(center.y - 0.61 * size) < 0.5)
        #expect(abs(hypot(left.x - right.x, left.y - right.y) - 0.25 * size) < 0.5)
        #expect(abs(left.y - right.y) < 0.5)          // horizontal
        #expect(left.x > right.x)                      // pas de miroir
    }

    /// Cadrage extrait d'une photo modèle : distance relative au petit côté
    /// (corrige la normalisation par axes) et centre normalisé.
    @Test func referenceFramingFromLandscapePhoto() throws {
        // Image paysage r=2 (ex. 1000×500) : yeux distants de 100 px
        // horizontaux → dx_norm = 0.1, distance/petit côté = 100/500 = 0.2
        let geometry = ReferenceFaceGeometry(
            boundingBox: CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.4),
            subjectLeftEye: CGPoint(x: 0.55, y: 0.5),
            subjectRightEye: CGPoint(x: 0.45, y: 0.5)
        )
        let face = AnalyzedFace(geometry: geometry, embedding: EmbeddingCodec.encode([1, 0]))
        let source = SourcePhoto(
            id: "modele", creationDate: nil, selectionIndex: 0,
            analysis: SourceFaceAnalysis(faces: [face], aspectRatio: 2)
        )
        let identity = PersonIdentity(prototype: [1, 0], referenceEmbeddings: [])
        let framing = try #require(ReferenceFraming(source: source, identity: identity))

        #expect(framing.sourceID == "modele")
        #expect(abs(framing.eyeDistance - 0.2) < 1e-6)
        #expect(abs(framing.center.x - 0.5) < 1e-6)
        #expect(abs(framing.center.y - 0.5) < 1e-6)
    }

    /// Les réglages priorisent le cadrage de référence sur le zoom progressif.
    @Test func settingsFramingPrefersReference() {
        var settings = MontageSettings()
        settings.progressiveZoom = true
        settings.referenceFraming = ReferenceFraming(
            sourceID: "x",
            center: CGPoint(x: 0.3, y: 0.6),
            eyeDistance: 0.25
        )
        let framing = settings.framing(frameIndex: 0, totalFrames: 10)
        #expect(framing.eyeDistancePerc == 0.25)
        #expect(framing.centerXPerc == 0.3)
        #expect(framing.centerYPerc == 0.6)

        settings.referenceFraming = nil
        let standard = settings.framing(frameIndex: 0, totalFrames: 10)
        #expect(standard.centerXPerc == 0.5)
        #expect(abs(standard.eyeDistancePerc - (1 - 2 * settings.zoomStart)) < 1e-9)
    }

    /// Le centre inter-yeux atterrit à (S/2, perc·S) — invariant imutils.
    @Test func eyesCenterLandsAtAnchor() {
        let size: CGFloat = 600
        let perc: CGFloat = 0.42
        let subjectLeft = CGPoint(x: 333, y: 127)
        let subjectRight = CGPoint(x: 145, y: 161)

        let m = FaceAlignment.transform(
            subjectLeftEye: subjectLeft, subjectRightEye: subjectRight,
            outputSize: size, eyePercentage: perc
        )
        let center = CGPoint(
            x: (subjectLeft.x + subjectRight.x) / 2,
            y: (subjectLeft.y + subjectRight.y) / 2
        ).applying(m)

        #expect(abs(center.x - size / 2) < 0.5)
        #expect(abs(center.y - perc * size) < 0.5)
    }

    /// Vérification de bout en bout sur pixels réels : une image synthétique
    /// avec deux pastilles blanches aux positions des yeux, rendue via
    /// alignedImage — les pastilles doivent se retrouver aux positions cibles.
    @Test func renderedImageHasEyesAtTargets() throws {
        let imageSize = CGSize(width: 400, height: 300)
        let subjectLeft = CGPoint(x: 260, y: 140)   // top-left coords
        let subjectRight = CGPoint(x: 140, y: 140)
        let outputSize: CGFloat = 200
        let perc: CGFloat = 0.45

        // Image noire avec deux pastilles blanches (en repère CI, y-up)
        let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: imageSize))
        func dot(at p: CGPoint) -> CIImage {
            let ciY = imageSize.height - p.y
            return CIImage(color: .white)
                .cropped(to: CGRect(x: p.x - 4, y: ciY - 4, width: 8, height: 8))
        }
        let source = dot(at: subjectLeft)
            .composited(over: dot(at: subjectRight))
            .composited(over: black)

        let aligned = FaceAlignment.alignedImage(
            source,
            subjectLeftEye: subjectLeft, subjectRightEye: subjectRight,
            outputSize: outputSize, eyePercentage: perc
        )
        let rendered = try #require(FrameRenderer.renderCGImage(aligned))
        #expect(rendered.width == Int(outputSize))
        #expect(rendered.height == Int(outputSize))

        // Lit la luminance aux positions cibles (repère top-left du bitmap)
        func luminance(at p: CGPoint, in image: CGImage) -> Double {
            let width = image.width, height = image.height
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: -p.x, y: -(CGFloat(height) - p.y), width: CGFloat(width), height: CGFloat(height)))
            return Double(pixel[0]) / 255
        }

        let targetRight = CGPoint(x: perc * outputSize, y: perc * outputSize)
        let targetLeft = CGPoint(x: (1 - perc) * outputSize, y: perc * outputSize)
        #expect(luminance(at: targetRight, in: rendered) > 0.5, "l'œil droit doit être à la position cible")
        #expect(luminance(at: targetLeft, in: rendered) > 0.5, "l'œil gauche doit être à la position cible")
        // Coin : doit être noir (fond)
        #expect(luminance(at: CGPoint(x: 5, y: 195), in: rendered) < 0.1)
    }
}
