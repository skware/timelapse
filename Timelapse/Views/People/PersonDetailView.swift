//
//  PersonDetailView.swift
//  Timelapse
//

import SwiftUI
import SwiftData
import PhotosUI

struct PersonDetailView: View {
    @Bindable var person: Person
    @Environment(\.modelContext) private var modelContext
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var isAnalyzing = false
    @State private var importError: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if person.references.isEmpty {
                    ContentUnavailableView(
                        "Aucune photo de référence",
                        systemImage: "face.dashed",
                        description: Text("Ajoutez quelques photos où le visage de \(person.name) est bien visible. Elles servent à le reconnaître dans vos photos sources.")
                    )
                    .padding(.top, 40)
                } else {
                    ForEach(sortedReferences) { reference in
                        ReferenceCard(
                            reference: reference,
                            confidence: confidence(for: reference),
                            isAnalyzing: isAnalyzing && reference.embedding == nil,
                            onDelete: { deleteReference(reference) }
                        )
                    }
                    .padding(.horizontal)

                    if hasUnusableReferences && !isAnalyzing {
                        Label(
                            "Aucun visage n'a été détecté sur les photos marquées — elles ne seront pas utilisées.",
                            systemImage: "info.circle"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                    }
                }
            }
            .padding(.vertical)
        }
        .navigationTitle(person.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                PhotosPicker(selection: $pickerItems, matching: .images) {
                    Label("Ajouter", systemImage: "plus")
                }
            }
        }
        .overlay {
            if isImporting {
                ProgressView("Import en cours…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert("Erreur d'import", isPresented: .init(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .onChange(of: pickerItems) {
            guard !pickerItems.isEmpty else { return }
            let items = pickerItems
            pickerItems = []
            Task { await importReferences(items) }
        }
        .task {
            // Migration (géométrie absente sur d'anciennes références) ou
            // prototype invalidé (suppression) → recalcule ce qui manque.
            let needsMigration = person.references.contains {
                $0.embedding != nil && $0.faceGeometryData == nil
            }
            let needsPrototype = person.prototypeEmbedding == nil
                && person.references.contains { $0.embedding != nil }
            guard needsMigration || needsPrototype, !isAnalyzing else { return }
            isAnalyzing = true
            await PersonPrototypeBuilder.updatePrototype(for: person)
            isAnalyzing = false
        }
    }

    /// Références classées par confiance décroissante ; celles sans visage
    /// détecté en dernier, départage par date d'ajout.
    private var sortedReferences: [ReferenceFace] {
        person.references.sorted { lhs, rhs in
            switch (confidence(for: lhs), confidence(for: rhs)) {
            case let (lhsScore?, rhsScore?) where lhsScore != rhsScore:
                return lhsScore > rhsScore
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                return lhs.addedAt < rhs.addedAt
            }
        }
    }

    private var hasUnusableReferences: Bool {
        person.references.contains { $0.embedding == nil }
    }

    /// Similarité cosinus de la référence au prototype de la personne
    /// (cohérence de cette photo avec les autres références).
    private func confidence(for reference: ReferenceFace) -> Float? {
        guard let prototypeData = person.prototypeEmbedding,
              let embeddingData = reference.embedding else { return nil }
        return EmbeddingCodec.cosineSimilarity(
            EmbeddingCodec.decode(embeddingData),
            EmbeddingCodec.decode(prototypeData)
        )
    }

    private func deleteReference(_ reference: ReferenceFace) {
        modelContext.delete(reference)
        person.prototypeEmbedding = nil  // invalide le prototype, recalculé au prochain besoin
    }

    private func importReferences(_ items: [PhotosPickerItem]) async {
        isImporting = true
        defer { isImporting = false }

        var failures = 0
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let imageData = ImageProcessing.downscaledJPEG(from: data, maxPixelSize: 1280),
                  let thumbnailData = ImageProcessing.downscaledJPEG(from: data, maxPixelSize: 300, quality: 0.7)
            else {
                failures += 1
                continue
            }
            let reference = ReferenceFace(
                assetLocalIdentifier: item.itemIdentifier,
                imageData: imageData,
                thumbnailData: thumbnailData
            )
            reference.person = person
            modelContext.insert(reference)
        }
        person.prototypeEmbedding = nil  // les références ont changé

        if failures > 0 {
            importError = "^[\(failures) photo](inflect: true) n'ont pas pu être importées."
        }

        // Calcule les embeddings des nouvelles références + met à jour le prototype.
        isAnalyzing = true
        await PersonPrototypeBuilder.updatePrototype(for: person)
        isAnalyzing = false
    }
}

/// Card d'une photo de référence : image avec ovale sur le visage détecté,
/// pourcentage de confiance et date d'ajout.
private struct ReferenceCard: View {
    let reference: ReferenceFace
    let confidence: Float?
    var isAnalyzing = false
    var onDelete: () -> Void = {}

    var body: some View {
        let uiImage = reference.thumbnailData.flatMap(UIImage.init(data:))
        VStack(spacing: 0) {
            Group {
                if let uiImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .overlay { Image(systemName: "photo") }
                }
            }
            .frame(height: 220)
            .frame(maxWidth: .infinity)
            .overlay {
                // Position du visage détecté (celui utilisé pour la reconnaissance)
                if let uiImage, let geometry = reference.faceGeometry {
                    FaceOvalOverlay(geometry: geometry, imageSize: uiImage.size)
                }
            }
            .clipped()
            .overlay(alignment: .topTrailing) {
                if isAnalyzing {
                    ProgressView()
                        .controlSize(.small)
                        .padding(6)
                        .background(.regularMaterial, in: Circle())
                        .padding(8)
                }
            }

            HStack {
                confidenceLabel
                Spacer()
                Text(reference.addedAt, format: .dateTime.day().month().year())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .contextMenu {
            Button("Supprimer", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }

    @ViewBuilder
    private var confidenceLabel: some View {
        if isAnalyzing {
            Label("Analyse…", systemImage: "hourglass")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if reference.embedding == nil {
            Label("Visage non détecté", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.yellow)
        } else if let confidence {
            let percent = Int((max(0, min(1, confidence)) * 100).rounded())
            Label("Confiance : \(percent) %", systemImage: "checkmark.seal.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(color(forPercent: percent))
        } else {
            Label("Confiance : —", systemImage: "checkmark.seal")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func color(forPercent percent: Int) -> Color {
        switch percent {
        case 75...: .green
        case 50..<75: .orange
        default: .red
        }
    }
}

/// Ovale matérialisant le visage détecté, mappé sur l'affichage aspect-fill
/// de la vignette et incliné selon la ligne des yeux.
struct FaceOvalOverlay: View {
    let geometry: ReferenceFaceGeometry
    let imageSize: CGSize

    var body: some View {
        GeometryReader { proxy in
            let rect = AspectFillMapper.mapRect(
                geometry.boundingBox,
                imageSize: imageSize,
                containerSize: proxy.size
            )
            Ellipse()
                .stroke(.orange, lineWidth: 2)
                .shadow(radius: 1)
                .frame(width: rect.width, height: rect.height)
                .rotationEffect(.radians(eyeLineAngle))
                .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(false)
    }

    /// Inclinaison de la ligne des yeux en pixels image (les coordonnées
    /// normalisées déforment l'angle si l'image n'est pas carrée). L'échelle
    /// aspect-fill étant uniforme, l'angle est conservé à l'affichage.
    private var eyeLineAngle: Double {
        let dx = (geometry.subjectLeftEye.x - geometry.subjectRightEye.x) * imageSize.width
        let dy = (geometry.subjectLeftEye.y - geometry.subjectRightEye.y) * imageSize.height
        return atan2(dy, dx)
    }
}
