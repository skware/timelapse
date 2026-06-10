//
//  MontageProgressView.swift
//  Timelapse
//
//  Progression de la génération + résultat : preview animée, partage,
//  sauvegarde dans Photos, liste des photos écartées.
//

import SwiftUI
import Photos

struct MontageProgressView: View {
    let viewModel: MontageBuilderViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var saveConfirmation = false
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Montage")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(viewModel.phase == .finished ? "Fermer" : "Annuler") {
                            dismiss()
                        }
                    }
                }
        }
        // Les fullScreenCover n'héritent pas des modificateurs de la hiérarchie
        .preferredColorScheme(.dark)
        .tint(.orange)
        .interactiveDismissDisabled(viewModel.phase.isRunning)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .idle, .preparingPrototype:
            progressView(label: "Préparation du modèle de visage…", fraction: nil)
        case .scanning(let done, let total):
            progressView(
                label: "Recherche du visage : \(done)/\(total)",
                fraction: total > 0 ? Double(done) / Double(total) : nil
            )
        case .rendering(let done, let total):
            progressView(
                label: "Création des frames : \(done)/\(total)",
                fraction: total > 0 ? Double(done) / Double(total) : nil
            )
        case .failed(let message):
            ContentUnavailableView {
                Label("Échec", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Fermer") { dismiss() }
            }
        case .finished:
            resultView
        }
    }

    private func progressView(label: String, fraction: Double?) -> some View {
        VStack(spacing: 16) {
            if let fraction {
                ProgressView(value: fraction)
                    .padding(.horizontal, 40)
            } else {
                ProgressView()
            }
            Text(label)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resultView: some View {
        ScrollView {
            VStack(spacing: 20) {
                Group {
                    if let url = viewModel.exportURL {
                        // lecture du fichier exporté lui-même : transitions
                        // et morphing rendus exactement comme à l'export
                        MontagePlayerView(url: url)
                    } else {
                        AnimatedFramesView(
                            frames: viewModel.previewFrames,
                            fps: viewModel.settings.fps,
                            crossfade: viewModel.settings.isCrossfadeEnabled
                        )
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal)

                Text("^[\(viewModel.matched.count) photo](inflect: true) dans le montage")
                    .font(.headline)

                if let url = viewModel.exportURL {
                    HStack(spacing: 12) {
                        ShareLink(item: url) {
                            Label("Partager", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            Task { await saveToPhotos(url: url) }
                        } label: {
                            Label("Enregistrer", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal)
                }

                if !viewModel.skipped.isEmpty {
                    skippedSection
                }
            }
            .padding(.vertical)
        }
        .alert("Enregistré dans Photos", isPresented: $saveConfirmation) {
            Button("OK", role: .cancel) {}
        }
        .alert("Échec de l'enregistrement", isPresented: .init(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
    }

    private var skippedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("^[\(viewModel.skipped.count) photo écartée](inflect: true)")
                .font(.headline)
            ForEach(viewModel.skipped) { skipped in
                Label(skipped.reason.label, systemImage: "xmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }

    private func saveToPhotos(url: URL) async {
        let isGIF = url.pathExtension.lowercased() == "gif"
        do {
            try await PHPhotoLibrary.shared().performChanges {
                if isGIF {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, fileURL: url, options: nil)
                } else {
                    PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
            }
            saveConfirmation = true
        } catch {
            saveError = error.localizedDescription
        }
    }
}

/// Lecture en boucle des frames de preview à la vitesse du montage,
/// avec fondu d'opacité si le montage utilise le fondu enchaîné.
struct AnimatedFramesView: View {
    let frames: [UIImage]
    let fps: Double
    var crossfade: Bool = false

    var body: some View {
        if frames.isEmpty {
            Rectangle()
                .fill(.quaternary)
                .overlay { Image(systemName: "film") }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / fps)) { context in
                let index = Int(context.date.timeIntervalSinceReferenceDate * fps) % frames.count
                ZStack {
                    if crossfade {
                        // image précédente en dessous : le fondu d'opacité
                        // de la nouvelle s'effectue par-dessus
                        Image(uiImage: frames[(index + frames.count - 1) % frames.count])
                            .resizable()
                            .scaledToFit()
                    }
                    Image(uiImage: frames[index])
                        .resizable()
                        .scaledToFit()
                        .id(index)
                        .transition(.opacity)
                }
                .animation(
                    crossfade ? .linear(duration: MontageSettings.crossfadeRatio / fps) : nil,
                    value: index
                )
            }
        }
    }
}
