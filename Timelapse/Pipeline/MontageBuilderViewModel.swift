//
//  MontageBuilderViewModel.swift
//  Timelapse
//
//  État observable du flux de génération : prototype → scan → tri → export.
//

import Foundation
import SwiftUI

@MainActor
@Observable
final class MontageBuilderViewModel {

    enum Phase: Equatable {
        case idle
        case preparingPrototype
        case scanning(done: Int, total: Int)
        case rendering(done: Int, total: Int)
        case finished
        case failed(String)

        var isRunning: Bool {
            switch self {
            case .preparingPrototype, .scanning, .rendering: true
            default: false
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var matched: [MatchedPhoto] = []
    private(set) var skipped: [SkippedPhoto] = []
    private(set) var previewFrames: [UIImage] = []
    private(set) var exportURL: URL?
    private(set) var settings = MontageSettings()

    func reset() {
        phase = .idle
        matched = []
        skipped = []
        previewFrames = []
        exportURL = nil
    }

    /// Pipeline complet : prototype de la personne, matching des analyses
    /// pré-calculées (analyse à l'import — seules les sources d'anciens
    /// projets sont scannées ici), tri selon les réglages, rendu + encodage.
    /// Retourne les sources complétées d'analyses fraîches (à persister).
    @discardableResult
    func run(person: Person, sources: [SourcePhoto], settings: MontageSettings) async -> [SourcePhoto] {
        reset()
        self.settings = settings

        phase = .preparingPrototype
        guard let identity = await PersonPrototypeBuilder.identity(for: person) else {
            phase = .failed("Aucun visage exploitable dans les photos de référence de \(person.name). Ajoutez des photos où son visage est bien visible.")
            return sources
        }

        // Analyse uniquement ce qui ne l'est pas déjà (projets antérieurs).
        var completedSources = sources
        let pending = sources.filter { $0.analysis == nil }
        if !pending.isEmpty {
            phase = .scanning(done: 0, total: pending.count)
            // closure typée explicitement : la trailing closure combinée aux
            // paramètres par défaut fait échouer l'inférence en Swift 6
            let onProgress: @MainActor @Sendable (Int, Int) -> Void = { [weak self] done, total in
                self?.phase = .scanning(done: done, total: total)
            }
            let analyses = await FaceProcessingPipeline.shared.analyzeSources(pending, progress: onProgress)
            completedSources = completedSources.map { source in
                var source = source
                if source.analysis == nil { source.analysis = analyses[source.id] }
                return source
            }
        }

        let scan = FaceProcessingPipeline.match(
            sources: completedSources,
            identity: identity,
            threshold: settings.matchThreshold,
            minCentering: settings.effectiveMinCentering
        )
        skipped = scan.skipped
        matched = Self.ordered(scan.matched, order: settings.order)

        guard !matched.isEmpty else {
            phase = .failed("\(person.name) n'a été reconnu·e sur aucune des photos sélectionnées. Essayez d'ajouter des photos de référence plus variées ou de baisser le seuil de reconnaissance.")
            return completedSources
        }

        phase = .rendering(done: 0, total: matched.count)
        do {
            let output = try await MontageExporter.shared.export(
                frames: matched,
                settings: settings
            ) { [weak self] done, total in
                self?.phase = .rendering(done: done, total: total)
            }
            previewFrames = output.previewFrames
            exportURL = output.url
            phase = .finished
        } catch {
            phase = .failed(error.localizedDescription)
        }
        return completedSources
    }

    /// Tri du montage : ordre de la liste, chronologique (date de prise de
    /// vue, fallback ordre de liste) ou optimisé (poses de visage proches
    /// entre frames consécutives — MontageOrderOptimizer).
    nonisolated static func ordered(_ photos: [MatchedPhoto], order: MontageSettings.Order) -> [MatchedPhoto] {
        switch order {
        case .selection:
            photos.sorted { $0.source.selectionIndex < $1.source.selectionIndex }
        case .chronological:
            photos.sorted {
                let lhs = $0.source.creationDate ?? .distantFuture
                let rhs = $1.source.creationDate ?? .distantFuture
                if lhs != rhs { return lhs < rhs }
                return $0.source.selectionIndex < $1.source.selectionIndex
            }
        case .optimized:
            MontageOrderOptimizer.optimizedOrder(
                photos.sorted { $0.source.selectionIndex < $1.source.selectionIndex }
            )
        }
    }
}
