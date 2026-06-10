//
//  MorphTransition.swift
//  Timelapse
//
//  Transition « morphing » entre deux frames alignées : les yeux étant déjà
//  épinglés aux mêmes positions, la seule différence géométrique entre les
//  visages est la position des autres traits. On résout la transformation
//  affine qui amène les traits de A (yeux + bouche) sur ceux de B, puis
//  pendant la transition chaque image est déformée vers la géométrie de
//  l'autre (A : identité → T, B : T⁻¹ → identité) avec fondu — le principe
//  du morphing facial, en version affine (3 correspondances).
//

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

nonisolated enum MorphTransition {

    /// Transformation affine qui envoie exactement 3 points sur 3 points
    /// (6 inconnues, 6 équations — résolution par Cramer).
    /// nil si les points sources sont colinéaires.
    static func affineTransform(from: [CGPoint], to: [CGPoint]) -> CGAffineTransform? {
        guard from.count == 3, to.count == 3 else { return nil }
        let p0 = from[0], p1 = from[1], p2 = from[2]

        // déterminant de la matrice [[x0,y0,1],[x1,y1,1],[x2,y2,1]]
        let determinant = p0.x * (p1.y - p2.y) - p0.y * (p1.x - p2.x)
            + (p1.x * p2.y - p2.x * p1.y)
        guard abs(determinant) > 1e-9 else { return nil }

        func solve(_ v0: CGFloat, _ v1: CGFloat, _ v2: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            // résout [a·x + c·y + t = v] pour les 3 points
            let a = (v0 * (p1.y - p2.y) - p0.y * (v1 - v2) + (v1 * p2.y - v2 * p1.y)) / determinant
            let c = (p0.x * (v1 - v2) - v0 * (p1.x - p2.x) + (p1.x * v2 - p2.x * v1)) / determinant
            let t = (p0.x * (p1.y * v2 - p2.y * v1) - p0.y * (p1.x * v2 - p2.x * v1)
                + v0 * (p1.x * p2.y - p2.x * p1.y)) / determinant
            return (a, c, t)
        }

        let (a, c, tx) = solve(to[0].x, to[1].x, to[2].x)
        let (b, d, ty) = solve(to[0].y, to[1].y, to[2].y)
        return CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
    }

    /// Interpolation linéaire des coefficients — valable ici car les
    /// transformations sont proches de l'identité (visages déjà alignés).
    static func lerp(_ from: CGAffineTransform, _ to: CGAffineTransform, t: CGFloat) -> CGAffineTransform {
        CGAffineTransform(
            a: from.a + (to.a - from.a) * t,
            b: from.b + (to.b - from.b) * t,
            c: from.c + (to.c - from.c) * t,
            d: from.d + (to.d - from.d) * t,
            tx: from.tx + (to.tx - from.tx) * t,
            ty: from.ty + (to.ty - from.ty) * t
        )
    }

    /// Frame de morphing entre deux frames alignées (S×S, même cadrage).
    /// `fromMouth`/`toMouth` : centres de bouche en pixels top-left de la
    /// frame. Sans bouche des deux côtés, repli sur le fondu simple.
    static func frame(
        from: CIImage,
        fromMouth: CGPoint?,
        to: CIImage,
        toMouth: CGPoint?,
        eyeTargets: (left: CGPoint, right: CGPoint),
        time t: CGFloat,
        side: CGFloat
    ) -> CIImage {
        guard let fromMouth, let toMouth,
              let mapping = affineTransform(
                  from: [eyeTargets.left, eyeTargets.right, fromMouth],
                  to: [eyeTargets.left, eyeTargets.right, toMouth]
              )
        else {
            return dissolved(from: from, to: to, time: t)
        }

        // A se déforme vers la géométrie de B, B arrive depuis celle de A
        let warpA = lerp(.identity, mapping, t: t)
        let warpB = lerp(mapping.inverted(), .identity, t: t)
        let warpedA = warped(from, by: warpA, side: side)
        let warpedB = warped(to, by: warpB, side: side)
        return dissolved(from: warpedA, to: warpedB, time: t)
    }

    /// Applique une matrice exprimée en repère top-left à une frame CIImage
    /// (y-up) : conjugaison par les flips verticaux, fond noir, recadrage.
    private static func warped(_ image: CIImage, by matrix: CGAffineTransform, side: CGFloat) -> CIImage {
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: side)
        let total = flip.concatenating(matrix).concatenating(flip)
        let frame = CGRect(x: 0, y: 0, width: side, height: side)
        let background = CIImage(color: .black).cropped(to: frame)
        return image
            .transformed(by: total, highQualityDownsample: true)
            .composited(over: background)
            .cropped(to: frame)
    }

    private static func dissolved(from: CIImage, to: CIImage, time: CGFloat) -> CIImage {
        let filter = CIFilter.dissolveTransition()
        filter.inputImage = from
        filter.targetImage = to
        filter.time = Float(time)
        return filter.outputImage?.cropped(to: to.extent) ?? to
    }
}
