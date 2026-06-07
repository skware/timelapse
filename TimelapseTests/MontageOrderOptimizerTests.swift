//
//  MontageOrderOptimizerTests.swift
//  TimelapseTests
//

import Testing
import Foundation
import CoreGraphics
@testable import Timelapse

struct MontageOrderOptimizerTests {

    /// Photo de test : yeux horizontaux centrés en `center`, écart `eyeDistance`.
    private func photo(id: String, center: CGPoint, eyeDistance: CGFloat = 0.2, tilt: CGFloat = 0) -> MatchedPhoto {
        let half = eyeDistance / 2
        let dx = half * cos(tilt)
        let dy = half * sin(tilt)
        return MatchedPhoto(
            source: SourcePhoto(id: id, creationDate: nil, selectionIndex: 0),
            subjectLeftEye: CGPoint(x: center.x + dx, y: center.y + dy),
            subjectRightEye: CGPoint(x: center.x - dx, y: center.y - dy),
            score: 1
        )
    }

    /// Deux groupes de poses éloignés : l'ordre optimisé doit regrouper
    /// chaque groupe (une seule transition coûteuse au lieu de N).
    @Test func clustersAreGrouped() {
        let photos = [
            photo(id: "gauche-1", center: CGPoint(x: 0.20, y: 0.5)),
            photo(id: "droite-1", center: CGPoint(x: 0.80, y: 0.5)),
            photo(id: "gauche-2", center: CGPoint(x: 0.22, y: 0.5)),
            photo(id: "droite-2", center: CGPoint(x: 0.82, y: 0.5)),
            photo(id: "gauche-3", center: CGPoint(x: 0.18, y: 0.5)),
            photo(id: "droite-3", center: CGPoint(x: 0.78, y: 0.5)),
        ]
        let ordered = MontageOrderOptimizer.optimizedOrder(photos)
        let sides = ordered.map { $0.id.hasPrefix("gauche") }

        // Une seule frontière gauche/droite dans la séquence
        let transitions = zip(sides, sides.dropFirst()).count { $0 != $1 }
        #expect(transitions == 1, "ordre obtenu : \(ordered.map(\.id))")
    }

    /// Le coût de l'ordre optimisé ne dépasse jamais celui de l'ordre initial.
    @Test func optimizedCostNeverWorse() {
        var generator = SeededRandom(seed: 42)
        let photos = (0..<60).map { index in
            photo(
                id: "p\(index)",
                center: CGPoint(x: generator.next(), y: generator.next()),
                eyeDistance: 0.1 + 0.3 * generator.next(),
                tilt: (generator.next() - 0.5) * 0.6
            )
        }
        let ordered = MontageOrderOptimizer.optimizedOrder(photos)

        #expect(ordered.count == photos.count)
        #expect(Set(ordered.map(\.id)) == Set(photos.map(\.id)), "permutation attendue")
        #expect(MontageOrderOptimizer.totalCost(of: ordered) <= MontageOrderOptimizer.totalCost(of: photos))
    }

    /// L'optimisé bat largement un ordre alterné pathologique.
    @Test func beatsAlternatingOrder() {
        let alternating = (0..<20).map { index in
            photo(id: "p\(index)", center: CGPoint(x: index.isMultiple(of: 2) ? 0.2 : 0.8, y: 0.5))
        }
        let ordered = MontageOrderOptimizer.optimizedOrder(alternating)
        let optimizedCost = MontageOrderOptimizer.totalCost(of: ordered)
        let alternatingCost = MontageOrderOptimizer.totalCost(of: alternating)
        #expect(optimizedCost < alternatingCost / 4,
                "optimisé \(optimizedCost) vs alterné \(alternatingCost)")
    }

    @Test func smallInputsAreStable() {
        #expect(MontageOrderOptimizer.optimizedOrder([]).isEmpty)
        let single = [photo(id: "seul", center: CGPoint(x: 0.5, y: 0.5))]
        #expect(MontageOrderOptimizer.optimizedOrder(single).map(\.id) == ["seul"])
        let pair = [
            photo(id: "a", center: CGPoint(x: 0.4, y: 0.5)),
            photo(id: "b", center: CGPoint(x: 0.6, y: 0.5)),
        ]
        #expect(MontageOrderOptimizer.optimizedOrder(pair).count == 2)
    }

    /// La distance intègre l'échelle et l'angle, pas seulement la position.
    @Test func distanceConsidersScaleAndAngle() {
        let reference = MontageOrderOptimizer.pose(of: photo(id: "r", center: CGPoint(x: 0.5, y: 0.5)))
        let samePlaceBigger = MontageOrderOptimizer.pose(
            of: photo(id: "s", center: CGPoint(x: 0.5, y: 0.5), eyeDistance: 0.4)
        )
        let samePlaceTilted = MontageOrderOptimizer.pose(
            of: photo(id: "t", center: CGPoint(x: 0.5, y: 0.5), tilt: 0.5)
        )
        #expect(MontageOrderOptimizer.distance(reference, samePlaceBigger) > 0.1)
        #expect(MontageOrderOptimizer.distance(reference, samePlaceTilted) > 0.1)
        #expect(MontageOrderOptimizer.distance(reference, reference) == 0)
    }
}

/// Générateur pseudo-aléatoire déterministe (LCG) pour des tests reproductibles.
private struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(state >> 33) / CGFloat(UInt32.max)
    }
}
