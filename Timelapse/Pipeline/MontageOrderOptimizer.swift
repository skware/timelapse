//
//  MontageOrderOptimizer.swift
//  Timelapse
//
//  Ordre « optimisé » du montage : minimise les sauts visuels entre frames
//  consécutives. Après alignement les yeux sont fixes, donc le saut perçu
//  entre deux frames est déterminé par la différence de transformation de
//  l'image source — c'est-à-dire par la pose du visage dans la photo :
//  centre des yeux (translation), distance inter-yeux (échelle), angle de
//  la ligne des yeux (rotation).
//
//  Trouver l'ordre qui minimise la somme des écarts consécutifs est un TSP
//  en chemin (NP-dur) → heuristique éprouvée et rapide : plus-proche-voisin
//  multi-départs puis amélioration 2-opt. O(N²) en temps et mémoire,
//  largement suffisant pour des montages de centaines de photos.
//

import Foundation
import CoreGraphics

nonisolated enum MontageOrderOptimizer {

    /// Pose du visage dans sa photo source (tout est sans dimension).
    struct Pose {
        let centerX: Float
        let centerY: Float
        /// Distance inter-yeux normalisée (≈ échelle du visage).
        let scale: Float
        /// Angle de la ligne des yeux, en radians.
        let angle: Float
    }

    /// Pondérations : centre et échelle sont déjà ~[0,1] ; l'angle (radians)
    /// est ramené à une échelle comparable. L'échelle pèse double : un
    /// changement de zoom du fond est le saut le plus visible.
    private static let scaleWeight: Float = 2.0
    private static let angleWeight: Float = 0.5

    static func pose(of photo: MatchedPhoto) -> Pose {
        let dx = Float(photo.subjectLeftEye.x - photo.subjectRightEye.x)
        let dy = Float(photo.subjectLeftEye.y - photo.subjectRightEye.y)
        return Pose(
            centerX: Float(photo.subjectLeftEye.x + photo.subjectRightEye.x) / 2,
            centerY: Float(photo.subjectLeftEye.y + photo.subjectRightEye.y) / 2,
            scale: (dx * dx + dy * dy).squareRoot(),
            angle: atan2f(dy, dx)
        )
    }

    /// Écart de pose entre deux photos (le « coût » d'une transition).
    static func distance(_ a: Pose, _ b: Pose) -> Float {
        let dx = a.centerX - b.centerX
        let dy = a.centerY - b.centerY
        let translation = (dx * dx + dy * dy).squareRoot()
        let scale = abs(a.scale - b.scale)
        var angle = abs(a.angle - b.angle)
        if angle > .pi { angle = 2 * .pi - angle }  // wrap
        return translation + scaleWeight * scale + angleWeight * angle
    }

    /// Coût total d'un ordre (somme des transitions consécutives).
    static func totalCost(of photos: [MatchedPhoto]) -> Float {
        guard photos.count > 1 else { return 0 }
        let poses = photos.map(pose(of:))
        var total: Float = 0
        for index in 1..<poses.count {
            total += distance(poses[index - 1], poses[index])
        }
        return total
    }

    /// Réordonne les photos pour minimiser la somme des écarts consécutifs.
    static func optimizedOrder(_ photos: [MatchedPhoto]) -> [MatchedPhoto] {
        let n = photos.count
        guard n > 2 else { return photos }

        // Matrice de distances (plate, n×n)
        let poses = photos.map(pose(of:))
        var dist = [Float](repeating: 0, count: n * n)
        for i in 0..<n {
            for j in (i + 1)..<n {
                let d = distance(poses[i], poses[j])
                dist[i * n + j] = d
                dist[j * n + i] = d
            }
        }

        func pathCost(_ path: [Int]) -> Float {
            var total: Float = 0
            for index in 1..<path.count {
                total += dist[path[index - 1] * n + path[index]]
            }
            return total
        }

        // Plus-proche-voisin depuis plusieurs départs répartis,
        // on garde le meilleur chemin.
        let startCount = min(n, 8)
        var bestPath: [Int] = []
        var bestCost = Float.greatestFiniteMagnitude
        for startIndex in 0..<startCount {
            let start = startIndex * n / startCount
            let path = nearestNeighborPath(from: start, distances: dist, count: n)
            let cost = pathCost(path)
            if cost < bestCost {
                bestCost = cost
                bestPath = path
            }
        }

        // Amélioration 2-opt : inverse les segments tant que ça réduit le coût.
        twoOptImprove(&bestPath, distances: dist, count: n)

        return bestPath.map { photos[$0] }
    }

    private static func nearestNeighborPath(from start: Int, distances: [Float], count n: Int) -> [Int] {
        var visited = [Bool](repeating: false, count: n)
        var path = [start]
        path.reserveCapacity(n)
        visited[start] = true
        var current = start
        for _ in 1..<n {
            var nearest = -1
            var nearestDistance = Float.greatestFiniteMagnitude
            let row = current * n
            for candidate in 0..<n where !visited[candidate] {
                let d = distances[row + candidate]
                if d < nearestDistance {
                    nearestDistance = d
                    nearest = candidate
                }
            }
            visited[nearest] = true
            path.append(nearest)
            current = nearest
        }
        return path
    }

    /// 2-opt pour un CHEMIN (pas un cycle) : remplacer les arêtes
    /// (i−1,i) et (j,j+1) par (i−1,j) et (i,j+1) revient à inverser path[i...j].
    /// Les extrémités sont aussi optimisées (arête virtuelle de coût nul).
    private static func twoOptImprove(_ path: inout [Int], distances: [Float], count n: Int) {
        let maxPasses = 25
        for _ in 0..<maxPasses {
            var improved = false
            for i in 0..<(n - 1) {
                let before = i > 0 ? path[i - 1] : -1
                for j in (i + 1)..<n {
                    let after = j < n - 1 ? path[j + 1] : -1
                    // coût actuel des arêtes touchées
                    var current: Float = 0
                    var proposed: Float = 0
                    if before >= 0 {
                        current += distances[before * n + path[i]]
                        proposed += distances[before * n + path[j]]
                    }
                    if after >= 0 {
                        current += distances[path[j] * n + after]
                        proposed += distances[path[i] * n + after]
                    }
                    if proposed + 1e-9 < current {
                        path[i...j].reverse()
                        improved = true
                    }
                }
            }
            if !improved { break }
        }
    }
}
