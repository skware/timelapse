//
//  SourcePhotoListView.swift
//  Timelapse
//
//  Liste des photos sources d'un TimeFace : vignette avec ovale sur le
//  visage retenu, confiance face au prototype de la personne, date.
//  Réordonnable par glisser (l'ordre manuel = ordre « liste » du montage),
//  suppression par swipe.
//

import SwiftUI
import Photos
import UIKit

struct SourcePhotoListView: View {
    @Binding var sources: [SourcePhoto]
    /// Réglages du TimeFace (ordre d'affichage, cadrage de référence…).
    @Binding var settings: MontageSettings
    /// Identité de la personne du TimeFace (nil = pas encore calculée).
    let identity: PersonIdentity?

    private var order: MontageSettings.Order { settings.order }
    private var threshold: Float { settings.matchThreshold }

    @State private var isShowingPicker = false
    @State private var isShowingAlbumPicker = false
    /// Photos en cours d'analyse (détection + embeddings), par identifiant.
    @State private var analyzingIDs: Set<String> = []
    /// Photo affichée en plein écran (tap sur la vignette).
    @State private var previewedSource: SourcePhoto?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Ordre", selection: $settings.order) {
                Text("Chronologique").tag(MontageSettings.Order.chronological)
                Text("Liste").tag(MontageSettings.Order.selection)
                Text("Optimisé").tag(MontageSettings.Order.optimized)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            List {
                // Visage trouvé mais sous le seuil de reconnaissance :
                // à vérifier (mauvaise photo ? seuil trop strict ?).
                if !discardedSources.isEmpty {
                    Section {
                        ForEach(discardedSources) { source in
                            SourcePhotoRow(
                                source: source,
                                match: identity.flatMap { source.bestMatch(identity: $0) },
                                threshold: threshold,
                                onTapImage: { previewedSource = source }
                            )
                            .moveDisabled(true)
                        }
                        .onDelete { deleteSources(at: $0, in: discardedSources) }
                    } header: {
                        Label("À vérifier", systemImage: "questionmark.circle.fill")
                            .foregroundStyle(.orange)
                    } footer: {
                        Text("La personne n'y est pas reconnue avec assez de confiance — ces photos seront écartées du montage. Vérifiez la photo ou baissez le seuil de reconnaissance.")
                    }
                }

                // Photos analysées sans aucun visage.
                if !noFaceSources.isEmpty {
                    Section {
                        ForEach(noFaceSources) { source in
                            SourcePhotoRow(
                                source: source,
                                match: nil,
                                threshold: threshold,
                                onTapImage: { previewedSource = source }
                            )
                            .moveDisabled(true)
                        }
                        .onDelete { deleteSources(at: $0, in: noFaceSources) }
                    } header: {
                        Label("Visage non détecté", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    } footer: {
                        Text("Ces photos seront écartées du montage.")
                    }
                }

                Section {
                    ForEach(displayedSources) { source in
                        SourcePhotoRow(
                            source: source,
                            match: identity.flatMap { source.bestMatch(identity: $0) },
                            threshold: threshold,
                            isAnalyzing: analyzingIDs.contains(source.id),
                            isFramingReference: settings.referenceFraming?.sourceID == source.id,
                            onTapImage: { previewedSource = source }
                        )
                        .moveDisabled(order != .selection)
                        // swipe vers la droite (l'appui long reste réservé au
                        // réordonnancement, le swipe gauche à la suppression)
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if settings.referenceFraming?.sourceID == source.id {
                                Button("Cadrage", systemImage: "viewfinder.slash") {
                                    settings.referenceFraming = nil
                                }
                                .tint(.gray)
                            } else if let identity,
                                      let framing = ReferenceFraming(source: source, identity: identity) {
                                Button("Cadrage", systemImage: "viewfinder") {
                                    settings.referenceFraming = framing
                                }
                                .tint(.orange)
                            }
                        }
                    }
                    .onMove(perform: moveSources)
                    .onDelete { deleteSources(at: $0, in: displayedSources) }
                } footer: {
                    Text(footerText)
                }
            }
        }
        .navigationTitle("^[\(sources.count) photo](inflect: true)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await analyzePendingSources() }
        .sheet(item: $previewedSource) { source in
            SourcePhotoPreviewSheet(
                source: source,
                settings: $settings,
                identity: identity
            )
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Ajouter des photos", systemImage: "photo.on.rectangle") {
                        isShowingPicker = true
                    }
                    Button("Ajouter un album", systemImage: "rectangle.stack") {
                        isShowingAlbumPicker = true
                    }
                } label: {
                    Label("Ajouter", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $isShowingPicker) {
            SourcePhotoPickerView(preselectedIdentifiers: sources.map(\.id)) { picked in
                isShowingPicker = false
                guard !picked.isEmpty else { return }
                // Conserve les analyses des photos déjà connues
                let known = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.analysis) })
                sources = picked.map { source in
                    var source = source
                    source.analysis = known[source.id] ?? nil
                    return source
                }
                reindex()
                Task { await analyzePendingSources() }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $isShowingAlbumPicker) {
            AlbumPickerView { picked in
                // Fusion : ajoute les photos de l'album absentes de la sélection
                let existing = Set(sources.map(\.id))
                let additions = picked.filter { !existing.contains($0.id) }
                guard !additions.isEmpty else { return }
                sources.append(contentsOf: additions)
                reindex()
                Task { await analyzePendingSources() }
            }
        }
    }

    /// Analyse immédiatement les photos jamais analysées (spinner par photo).
    private func analyzePendingSources() async {
        let pending = sources.filter { $0.analysis == nil }
        guard !pending.isEmpty, analyzingIDs.isEmpty else { return }
        analyzingIDs = Set(pending.map(\.id))
        defer { analyzingIDs = [] }

        let analyses = await FaceProcessingPipeline.shared.analyzeSources(pending)
        sources = sources.map { source in
            var source = source
            if source.analysis == nil { source.analysis = analyses[source.id] }
            return source
        }
    }

    /// Photos analysées dont AUCUN visage n'a été détecté.
    private var noFaceSources: [SourcePhoto] {
        sources.filter { $0.analysis?.faces.isEmpty == true }
    }

    /// Photos avec visage(s) mais dont le meilleur score est sous le seuil :
    /// elles seront écartées du montage → à vérifier.
    private var discardedSources: [SourcePhoto] {
        guard let identity else { return [] }
        return sources.filter { source in
            guard source.analysis?.faces.isEmpty == false,
                  let best = source.bestMatch(identity: identity) else { return false }
            return best.score < threshold
        }
    }

    /// Sources de la section principale (reconnues ou en cours d'analyse),
    /// dans l'ordre du montage sélectionné.
    private var displayedSources: [SourcePhoto] {
        let excluded = Set((noFaceSources + discardedSources).map(\.id))
        let usable = sources.filter { !excluded.contains($0.id) }
        switch order {
        case .selection:
            return usable
        case .chronological:
            return usable.sorted {
                let lhs = $0.creationDate ?? .distantFuture
                let rhs = $1.creationDate ?? .distantFuture
                if lhs != rhs { return lhs < rhs }
                return $0.selectionIndex < $1.selectionIndex
            }
        case .optimized:
            guard let identity else { return usable }
            var matched: [MatchedPhoto] = []
            var unmatched: [SourcePhoto] = []
            for source in usable {
                if let best = source.bestMatch(identity: identity) {
                    matched.append(MatchedPhoto(
                        source: source,
                        subjectLeftEye: best.face.geometry.subjectLeftEye,
                        subjectRightEye: best.face.geometry.subjectRightEye,
                        score: best.score
                    ))
                } else {
                    unmatched.append(source)
                }
            }
            // photos en attente d'analyse à la fin
            return MontageOrderOptimizer.optimizedOrder(matched).map(\.source) + unmatched
        }
    }

    private var footerText: String {
        let confidence = "La confiance est calculée pour la personne du TimeFace. Balayez vers la gauche pour retirer une photo, vers la droite (ou touchez l'image) pour définir le cadrage du montage."
        return switch order {
        case .selection:
            "Appuyez longuement puis glissez pour réordonner. " + confidence
        case .chronological:
            "Photos triées par date de prise de vue. " + confidence
        case .optimized:
            "Ordre minimisant les changements de cadrage entre photos consécutives. " + confidence
        }
    }

    private func moveSources(from offsets: IndexSet, to destination: Int) {
        guard order == .selection else { return }
        // Les offsets visent la liste AFFICHÉE (sans les sections « À
        // vérifier »/« Visage non détecté ») : on réordonne cette liste puis
        // on reconstruit le tableau complet, écartées à la suite.
        var displayed = displayedSources
        displayed.move(fromOffsets: offsets, toOffset: destination)
        let displayedIDs = Set(displayed.map(\.id))
        let excluded = sources.filter { !displayedIDs.contains($0.id) }
        sources = displayed + excluded
        reindex()
    }

    /// Suppression par identifiant : les offsets visent la section affichée.
    private func deleteSources(at offsets: IndexSet, in section: [SourcePhoto]) {
        let ids = Set(offsets.map { section[$0].id })
        sources.removeAll { ids.contains($0.id) }
        reindex()
    }

    /// L'ordre manuel fait référence : réaligne selectionIndex sur la liste.
    private func reindex() {
        for index in sources.indices {
            sources[index].selectionIndex = index
        }
    }
}

private struct SourcePhotoRow: View {
    let source: SourcePhoto
    let match: (face: AnalyzedFace, score: Float)?
    let threshold: Float
    var isAnalyzing = false
    var isFramingReference = false
    var onTapImage: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            SourceThumbnailView(assetIdentifier: source.id, faceGeometry: match?.face.geometry)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onTapGesture(perform: onTapImage)

            VStack(alignment: .leading, spacing: 4) {
                statusLabel
                HStack(spacing: 8) {
                    if let date = source.creationDate {
                        Text(date, format: .dateTime.day().month().year())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Date inconnue")
                            .foregroundStyle(.tertiary)
                    }
                    if let match {
                        if let yaw = match.face.geometry.yawDegrees {
                            // rotation gauche/droite (yaw), 0° = de face
                            Label("\(yaw, format: .number.precision(.fractionLength(1)))°", systemImage: "rotate.3d")
                                .foregroundStyle(.secondary)
                        }
                        let tilt = match.face.geometry.tiltDegrees(
                            imageAspectRatio: source.analysis?.aspectRatio ?? 1
                        )
                        Label("\(tilt, format: .number.precision(.fractionLength(1)))°", systemImage: "angle")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.footnote)
            }

            if isFramingReference {
                Spacer()
                Image(systemName: "viewfinder")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Photo de cadrage")
            }
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        if isAnalyzing || source.analysis == nil {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Analyse…")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        } else if source.analysis?.faces.isEmpty == true {
            Label("Visage non détecté", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
        } else if let match {
            let percent = Int((max(0, min(1, match.score)) * 100).rounded())
            Label(
                match.score >= threshold ? "Confiance : \(percent) %" : "Confiance : \(percent) % (sous le seuil)",
                systemImage: match.score >= threshold ? "checkmark.seal.fill" : "questionmark.circle"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(match.score >= threshold ? .green : .orange)
        } else {
            Label("Confiance : —", systemImage: "checkmark.seal")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// Vignette d'un PHAsset chargée en asynchrone, avec ovale sur le visage.
private struct SourceThumbnailView: View {
    let assetIdentifier: String
    let faceGeometry: ReferenceFaceGeometry?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .overlay {
                        if let faceGeometry {
                            FaceOvalOverlay(geometry: faceGeometry, imageSize: image.size)
                        }
                    }
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .task(id: assetIdentifier) {
            image = await Self.loadThumbnail(assetIdentifier: assetIdentifier)
        }
    }

    nonisolated static func loadThumbnail(assetIdentifier: String) async -> UIImage? {
        await loadImage(assetIdentifier: assetIdentifier, side: 240)
    }

    /// Charge un PHAsset en .aspectFit (cadrage complet conservé — la
    /// géométrie normalisée du visage reste valable, le recadrage
    /// d'affichage étant géré par AspectFillMapper).
    nonisolated static func loadImage(assetIdentifier: String, side: CGFloat) async -> UIImage? {
        guard let asset = ImageLoader.fetchAssets(localIdentifiers: [assetIdentifier])[assetIdentifier] else {
            return nil
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if degraded { return }
                continuation.resume(returning: image)
            }
        }
    }
}

/// Photo affichée en plein écran dans un sheet modal, avec l'action
/// « Utiliser pour le cadrage » : la position et la taille du visage de
/// cette photo deviennent le cadrage de toutes les frames du montage.
private struct SourcePhotoPreviewSheet: View {
    let source: SourcePhoto
    @Binding var settings: MontageSettings
    let identity: PersonIdentity?
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    private var isFramingReference: Bool {
        settings.referenceFraming?.sourceID == source.id
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                framingButton
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            image = await SourceThumbnailView.loadImage(assetIdentifier: source.id, side: 2048)
        }
    }

    @ViewBuilder
    private var framingButton: some View {
        if isFramingReference {
            Button {
                settings.referenceFraming = nil
                dismiss()
            } label: {
                Label("Ne plus utiliser pour le cadrage", systemImage: "viewfinder.slash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        } else if let identity,
                  let framing = ReferenceFraming(source: source, identity: identity) {
            VStack(spacing: 6) {
                Text("Le montage placera tous les visages à la position et à la taille de celui-ci.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    settings.referenceFraming = framing
                    dismiss()
                } label: {
                    Label("Utiliser pour le cadrage", systemImage: "viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            Label("Visage non reconnu — cette photo ne peut pas définir le cadrage.", systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
