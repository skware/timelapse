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

    /// Pipeline complet : prototype de la personne, scan des sources,
    /// tri selon les réglages, rendu + encodage.
    func run(person: Person, sources: [SourcePhoto], settings: MontageSettings) async {
        reset()
        self.settings = settings

        phase = .preparingPrototype
        guard let prototype = await PersonPrototypeBuilder.updatePrototype(for: person) else {
            phase = .failed("Aucun visage exploitable dans les photos de référence de \(person.name). Ajoutez des photos où son visage est bien visible.")
            return
        }

        phase = .scanning(done: 0, total: sources.count)
        let scan = await FaceProcessingPipeline.shared.scan(
            sources: sources,
            prototype: prototype,
            threshold: settings.matchThreshold
        ) { [weak self] done, total in
            self?.phase = .scanning(done: done, total: total)
        }
        skipped = scan.skipped
        matched = Self.ordered(scan.matched, order: settings.order)

        guard !matched.isEmpty else {
            phase = .failed("\(person.name) n'a été reconnu·e sur aucune des photos sélectionnées. Essayez d'ajouter des photos de référence plus variées ou de baisser le seuil de reconnaissance.")
            return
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
    }

    /// Tri du montage : tel quel (ordre de sélection) ou chronologique
    /// (date de prise de vue, fallback ordre de sélection sans date).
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
        }
    }
}
