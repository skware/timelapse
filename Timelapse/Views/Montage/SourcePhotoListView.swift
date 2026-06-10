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
    @State private var isShowingReview = false
    /// Suppression de masse en attente de confirmation.
    @State private var pendingRemoval: PendingRemoval?

    struct PendingRemoval: Identifiable {
        let id = UUID()
        let sectionTitle: String
        let sources: [SourcePhoto]
    }
    /// Photo affichée en plein écran (tap sur la vignette).
    @State private var previewedSource: SourcePhoto?
    /// Classification mémoïsée (sections + matching), calculée hors main thread.
    @State private var classification = SourceClassification()

    nonisolated struct SourceClassification: Sendable {
        var noFace: [SourcePhoto] = []
        var discarded: [SourcePhoto] = []
        /// Section principale, dans l'ordre du montage.
        var displayed: [SourcePhoto] = []
        var matches: [String: SourceMatch] = [:]
    }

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
                // Photos écartées (sous le seuil ou trop décentrées) :
                // tri une par une, façon Tinder, via « Vérifier maintenant ».
                if !discardedSources.isEmpty {
                    Section {
                        Button {
                            isShowingReview = true
                        } label: {
                            HStack {
                                Label {
                                    Text("^[\(discardedSources.count) photo](inflect: true) à trier")
                                } icon: {
                                    Image(systemName: "rectangle.stack.badge.person.crop")
                                }
                                Spacer()
                                Text("Vérifier maintenant")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .foregroundStyle(.primary)
                    } header: {
                        HStack {
                            Label("À vérifier", systemImage: "questionmark.circle.fill")
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Tout retirer", role: .destructive) {
                                pendingRemoval = PendingRemoval(sectionTitle: "À vérifier", sources: discardedSources)
                            }
                            .font(.footnote)
                        }
                    } footer: {
                        Text("La personne n'y est pas reconnue avec assez de confiance, ou le visage est trop décentré. Balayez chaque photo : à droite pour la garder quand même, à gauche pour la retirer.")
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
                        HStack {
                            Label("Visage non détecté", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Spacer()
                            Button("Tout retirer", role: .destructive) {
                                pendingRemoval = PendingRemoval(sectionTitle: "Visage non détecté", sources: noFaceSources)
                            }
                            .font(.footnote)
                        }
                    } footer: {
                        Text("Ces photos seront écartées du montage.")
                    }
                }

                Section {
                    ForEach(displayedSources) { source in
                        SourcePhotoRow(
                            source: source,
                            match: classification.matches[source.id],
                            threshold: threshold,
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
                } header: {
                    HStack {
                        Label("Reconnues", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("Tout retirer", role: .destructive) {
                            pendingRemoval = PendingRemoval(sectionTitle: "Reconnues", sources: displayedSources)
                        }
                        .font(.footnote)
                    }
                } footer: {
                    Text(footerText)
                }
            }
        }
        .navigationTitle("^[\(sources.count) photo](inflect: true)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reclassify() }
        .onChange(of: sources) { reclassify() }
        .onChange(of: settings) { reclassify() }
        .onChange(of: identity) { reclassify() }
        .alert(
            "Retirer ces photos ?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            presenting: pendingRemoval
        ) { removal in
            Button("Retirer", role: .destructive) {
                removeAll(removal.sources)
            }
            Button("Annuler", role: .cancel) {}
        } message: { removal in
            Text("^[\(removal.sources.count) photo](inflect: true) de la section « \(removal.sectionTitle) » seront retirées de la sélection. Elles restent dans votre photothèque.")
        }
        .sheet(item: $previewedSource) { source in
            SourcePhotoPreviewSheet(
                source: source,
                settings: $settings,
                identity: identity
            )
        }
        .fullScreenCover(isPresented: $isShowingReview) {
            ReviewSwipeView(
                sources: $sources,
                identity: identity,
                settings: settings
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
                // l'analyse est déclenchée par l'éditeur (onChange de sources)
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
                // l'analyse est déclenchée par l'éditeur (onChange de sources)
            }
        }
    }

    // raccourcis vers la classification mémoïsée
    private var noFaceSources: [SourcePhoto] { classification.noFace }
    private var discardedSources: [SourcePhoto] { classification.discarded }
    private var displayedSources: [SourcePhoto] { classification.displayed }

    /// Recalcule la classification HORS du main thread — le matching
    /// (décodage des embeddings + cosinus) et l'ordre optimisé (TSP O(N²))
    /// coûtent trop cher pour être des computed appelés à chaque render.
    private func reclassify() {
        let snapshot = sources
        let identitySnapshot = identity
        let thresholdSnapshot = threshold
        let centeringSnapshot = settings.effectiveMinCentering
        let orderSnapshot = order
        Task {
            classification = await Self.classify(
                sources: snapshot,
                identity: identitySnapshot,
                threshold: thresholdSnapshot,
                minCentering: centeringSnapshot,
                order: orderSnapshot
            )
        }
    }

    @concurrent
    nonisolated private static func classify(
        sources: [SourcePhoto],
        identity: PersonIdentity?,
        threshold: Float,
        minCentering: Double,
        order: MontageSettings.Order
    ) async -> SourceClassification {
        var result = SourceClassification()
        var kept: [SourcePhoto] = []

        for source in sources {
            if source.analysis?.faces.isEmpty == true {
                result.noFace.append(source)
                continue
            }
            guard let identity, let best = source.bestMatch(identity: identity) else {
                kept.append(source)  // en cours d'analyse ou sans identité
                continue
            }
            result.matches[source.id] = SourceMatch(face: best.face, score: best.score)
            let isDiscarded = source.forceInclude != true
                && (best.score < threshold
                    || best.face.geometry.centeringScore < minCentering)
            if isDiscarded {
                result.discarded.append(source)
            } else {
                kept.append(source)
            }
        }

        switch order {
        case .selection:
            result.displayed = kept
        case .chronological:
            result.displayed = kept.sorted {
                let lhs = $0.creationDate ?? .distantFuture
                let rhs = $1.creationDate ?? .distantFuture
                if lhs != rhs { return lhs < rhs }
                return $0.selectionIndex < $1.selectionIndex
            }
        case .optimized:
            var matched: [MatchedPhoto] = []
            var unmatched: [SourcePhoto] = []
            for source in kept {
                if let match = result.matches[source.id] {
                    matched.append(MatchedPhoto(
                        source: source,
                        subjectLeftEye: match.face.geometry.subjectLeftEye,
                        subjectRightEye: match.face.geometry.subjectRightEye,
                        score: match.score
                    ))
                } else {
                    unmatched.append(source)
                }
            }
            // photos en attente d'analyse à la fin
            result.displayed = MontageOrderOptimizer.optimizedOrder(matched).map(\.source) + unmatched
        }
        return result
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

    /// Retire toutes les photos d'une section (bouton du header).
    private func removeAll(_ section: [SourcePhoto]) {
        let ids = Set(section.map(\.id))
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

/// Visage retenu + score d'une photo, mémoïsés par la classification.
nonisolated struct SourceMatch: Sendable {
    let face: AnalyzedFace
    let score: Float
}

private struct SourcePhotoRow: View {
    let source: SourcePhoto
    let match: SourceMatch?
    let threshold: Float
    var minCentering: Double = 0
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
                        // centrage du visage dans la photo
                        let centering = Int((match.face.geometry.centeringScore * 100).rounded())
                        Label("\(centering) %", systemImage: "scope")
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
            if source.forceInclude == true {
                Label("Gardée : \(percent) %", systemImage: "hand.thumbsup.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
            } else if match.score < threshold {
                Label("Confiance : \(percent) % (sous le seuil)", systemImage: "questionmark.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            } else if match.face.geometry.centeringScore < minCentering {
                let centering = Int((match.face.geometry.centeringScore * 100).rounded())
                Label("Trop décentrée : \(centering) %", systemImage: "scope")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            } else {
                Label("Confiance : \(percent) %", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
            }
        } else {
            Label("Confiance : —", systemImage: "checkmark.seal")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// Vignette d'un PHAsset chargée en asynchrone, avec ovale sur le visage.
struct SourceThumbnailView: View {
    let assetIdentifier: String
    let faceGeometry: ReferenceFaceGeometry?
    /// Côté de chargement (240 pour les rows, plus grand pour les cartes).
    var loadSide: CGFloat = 240
    /// .fill pour les vignettes carrées (rognées), .fit pour voir l'image entière.
    var displayMode: ContentMode = .fill
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: displayMode)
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
            image = await Self.loadImage(assetIdentifier: assetIdentifier, side: loadSide)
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
