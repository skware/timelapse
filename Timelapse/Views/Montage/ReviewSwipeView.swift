//
//  ReviewSwipeView.swift
//  Timelapse
//
//  Tri des photos « à vérifier » façon Tinder : swipe à droite = garder
//  (forcée au montage malgré les seuils), swipe à gauche = retirer de la
//  sélection. Chaque carte affiche la photo (entière, aspect fit) avec
//  l'ovale du visage et les métadonnées.
//
//  Performance : les cartes sont des sous-vues Equatable — le drag (offset
//  appliqué par le parent) ne ré-évalue pas leur contenu, sinon le matching
//  (cosinus sur les embeddings) serait recalculé à chaque frame du geste.
//

import SwiftUI

struct ReviewSwipeView: View {
    @Binding var sources: [SourcePhoto]
    let identity: PersonIdentity?
    let settings: MontageSettings
    @Environment(\.dismiss) private var dismiss

    /// File des photos à trier (figée à l'ouverture).
    @State private var queue: [SourcePhoto] = []
    @State private var totalCount = 0
    @State private var dragOffset: CGSize = .zero
    /// Carte en cours d'animation de sortie, rendue au-dessus de la pile :
    /// elle quitte l'écran PENDANT que la suivante est promue (pas de trou).
    @State private var exitingSource: SourcePhoto?
    @State private var exitOffset: CGSize = .zero

    /// Sortie en cours : décisions et drag désactivés.
    private var isDismissingCard: Bool { exitingSource != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if !queue.isEmpty || isDismissingCard {
                    // Pile : les 2 premières cartes, identité stable par photo —
                    // à la promotion (removeFirst animé), la carte de fond glisse
                    // continûment de (0.94, 0.6) vers (1, 1) au lieu de sauter,
                    // pendant que la carte décidée sort par-dessus.
                    ZStack {
                        ForEach(Array(queue.prefix(2).enumerated()).reversed(), id: \.element.id) { index, source in
                            let isTop = index == 0
                            ReviewCard(source: source, identity: identity, settings: settings)
                                .equatable()
                                .scaleEffect(isTop ? 1 : 0.94)
                                .opacity(isTop ? 1 : 0.6)
                                .offset(isTop && !isDismissingCard ? dragOffset : .zero)
                                .rotationEffect(.degrees(isTop && !isDismissingCard ? Double(dragOffset.width) / 18 : 0))
                                .overlay(alignment: .topLeading) {
                                    decisionBadge("GARDER", color: .green)
                                        .opacity(isTop ? max(0, Double(dragOffset.width) / 120) : 0)
                                }
                                .overlay(alignment: .topTrailing) {
                                    decisionBadge("RETIRER", color: .red)
                                        .opacity(isTop ? max(0, Double(-dragOffset.width) / 120) : 0)
                                }
                                .zIndex(isTop ? 1 : 0)
                                // retrait instantané (la sortie visible est
                                // assurée par la carte superposée ci-dessous),
                                // insertion en fondu pour la carte de fond
                                .transition(.asymmetric(insertion: .opacity, removal: .identity))
                        }

                        // carte décidée, en train de quitter l'écran
                        if let exitingSource {
                            ReviewCard(source: exitingSource, identity: identity, settings: settings)
                                .equatable()
                                .offset(exitOffset)
                                .rotationEffect(.degrees(Double(exitOffset.width) / 18))
                                .zIndex(2)
                                .allowsHitTesting(false)
                        }
                    }
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard !isDismissingCard else { return }
                                dragOffset = value.translation
                            }
                            .onEnded { value in
                                guard !isDismissingCard else { return }
                                if value.translation.width > 120 {
                                    decide(keep: true)
                                } else if value.translation.width < -120 {
                                    decide(keep: false)
                                } else {
                                    withAnimation(.spring(duration: 0.3)) {
                                        dragOffset = .zero
                                    }
                                }
                            }
                    )
                    .padding(.horizontal)
                    .frame(maxHeight: .infinity)

                    HStack(spacing: 60) {
                        Button {
                            decide(keep: false)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.title.weight(.bold))
                                .foregroundStyle(.red)
                                .padding(20)
                                .background(.regularMaterial, in: Circle())
                        }
                        Button {
                            decide(keep: true)
                        } label: {
                            Image(systemName: "checkmark")
                                .font(.title.weight(.bold))
                                .foregroundStyle(.green)
                                .padding(20)
                                .background(.regularMaterial, in: Circle())
                        }
                    }
                    .padding(.bottom)
                } else {
                    ContentUnavailableView(
                        "Tout est vérifié",
                        systemImage: "checkmark.circle",
                        description: Text("Toutes les photos à vérifier ont été triées.")
                    )
                }
            }
            .navigationTitle(queue.isEmpty
                ? "À vérifier"
                : "À vérifier (\(totalCount - queue.count + 1)/\(totalCount))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard queue.isEmpty else { return }
            queue = discardedSources
            totalCount = queue.count
        }
    }

    private func decisionBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.title2.weight(.heavy))
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 3))
            .rotationEffect(.degrees(text == "GARDER" ? -12 : 12))
            .padding(18)
    }

    // MARK: - Décisions

    private func decide(keep: Bool) {
        guard !isDismissingCard, let current = queue.first else { return }

        // La carte décidée passe en « sortante » (rendue au-dessus) : la
        // suivante est promue IMMÉDIATEMENT (scale/opacité animés), pendant
        // que la sortante quitte l'écran dans le sens du geste — aucun
        // moment où seule la carte assombrie est visible.
        exitingSource = current
        exitOffset = dragOffset
        dragOffset = .zero
        withAnimation(.spring(duration: 0.3)) {
            queue.removeFirst()
        }
        withAnimation(.easeOut(duration: 0.22)) {
            exitOffset = CGSize(width: keep ? 700 : -700, height: exitOffset.height)
        }

        if keep {
            // forcée : incluse au montage malgré les seuils
            if let index = sources.firstIndex(where: { $0.id == current.id }) {
                sources[index].forceInclude = true
            }
        } else {
            sources.removeAll { $0.id == current.id }
        }

        Task {
            try? await Task.sleep(for: .milliseconds(230))
            exitingSource = nil
            exitOffset = .zero
            if queue.isEmpty {
                dismiss()
            }
        }
    }

    /// Même définition que la section « À vérifier » de la liste.
    private var discardedSources: [SourcePhoto] {
        guard let identity else { return [] }
        return sources.filter { source in
            guard source.forceInclude != true,
                  source.analysis?.faces.isEmpty == false,
                  let best = source.bestMatch(identity: identity) else { return false }
            return best.score < settings.matchThreshold
                || best.face.geometry.centeringScore < settings.effectiveMinCentering
        }
    }
}

/// Carte d'une photo à vérifier. Equatable par identifiant : son contenu
/// (image, matching, métadonnées) n'est pas recalculé pendant le drag.
private struct ReviewCard: View, Equatable {
    let source: SourcePhoto
    let identity: PersonIdentity?
    let settings: MontageSettings

    static func == (lhs: ReviewCard, rhs: ReviewCard) -> Bool {
        lhs.source.id == rhs.source.id
    }

    var body: some View {
        let match = identity.flatMap { source.bestMatch(identity: $0) }
        VStack(spacing: 0) {
            // image ENTIÈRE (fit) — jamais étirée ni débordante
            SourceThumbnailView(
                assetIdentifier: source.id,
                faceGeometry: match?.face.geometry,
                loadSide: 1024,
                displayMode: .fit
            )
            .frame(maxWidth: .infinity, maxHeight: 440)

            VStack(alignment: .leading, spacing: 6) {
                reasonLabel(match: match)
                HStack(spacing: 10) {
                    if let geometry = match?.face.geometry {
                        Label("\(Int((geometry.centeringScore * 100).rounded())) %", systemImage: "scope")
                        if let yaw = geometry.yawDegrees {
                            Label("\(yaw, format: .number.precision(.fractionLength(1)))°", systemImage: "rotate.3d")
                        }
                        let tilt = geometry.tiltDegrees(imageAspectRatio: source.analysis?.aspectRatio ?? 1)
                        Label("\(tilt, format: .number.precision(.fractionLength(1)))°", systemImage: "angle")
                    }
                    Spacer()
                    if let date = source.creationDate {
                        Text(date, format: .dateTime.day().month().year())
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(radius: 8)
    }

    @ViewBuilder
    private func reasonLabel(match: (face: AnalyzedFace, score: Float)?) -> some View {
        if let match {
            let percent = Int((max(0, min(1, match.score)) * 100).rounded())
            if match.score < settings.matchThreshold {
                Label("Confiance : \(percent) % — sous le seuil", systemImage: "questionmark.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            } else {
                Label("Visage trop décentré", systemImage: "scope")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
    }
}
