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
    @State private var isShowingCamera = false
    @State private var isShowingLibraryPicker = false
    @State private var importError: String?

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible())]

    var body: some View {
        ScrollView {
            if person.references.isEmpty {
                ContentUnavailableView(
                    "Aucune photo de référence",
                    systemImage: "face.dashed",
                    description: Text("Ajoutez quelques photos où le visage de \(person.name) est bien visible. Elles servent à le reconnaître dans vos photos sources.")
                )
                .padding(.top, 40)
            } else {
                LazyVGrid(columns: columns, alignment: .center, spacing: 10) {
                    ForEach(sortedReferences) { reference in
                        ReferenceCard(
                            reference: reference,
                            confidence: confidence(for: reference),
                            isAnalyzing: isAnalyzing && reference.embedding == nil,
                            onDelete: { deleteReference(reference) }
                        )
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)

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
        .navigationTitle(person.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    // un PhotosPicker DANS un Menu ne se présente pas →
                    // bouton + modificateur .photosPicker(isPresented:)
                    Button("Choisir dans la photothèque", systemImage: "photo.on.rectangle") {
                        isShowingLibraryPicker = true
                    }
                    if CameraCaptureView.isAvailable {
                        Button("Prendre une photo", systemImage: "camera") {
                            isShowingCamera = true
                        }
                    }
                } label: {
                    Label("Ajouter", systemImage: "plus")
                }
            }
        }
        .photosPicker(isPresented: $isShowingLibraryPicker, selection: $pickerItems, matching: .images)
        .fullScreenCover(isPresented: $isShowingCamera) {
            CameraCaptureView { image in
                isShowingCamera = false
                guard let image else { return }
                Task { await importCapturedImage(image) }
            }
            .ignoresSafeArea()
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
            // Migration : date de prise de vue absente sur d'anciennes
            // références liées à la photothèque → récupère PHAsset.creationDate.
            let undated = person.references.filter {
                $0.captureDate == nil && $0.assetLocalIdentifier != nil
            }
            if !undated.isEmpty {
                let assets = ImageLoader.fetchAssets(
                    localIdentifiers: undated.compactMap(\.assetLocalIdentifier)
                )
                for reference in undated {
                    if let identifier = reference.assetLocalIdentifier {
                        reference.captureDate = assets[identifier]?.creationDate
                    }
                }
            }

            // Migration (géométrie absente ou sans bouche sur d'anciennes
            // références) ou prototype invalidé → recalcule ce qui manque.
            let needsMigration = person.references.contains {
                $0.embedding != nil && ($0.faceGeometryData == nil
                    || $0.faceGeometry?.mouthCenter == nil
                    || $0.faceGeometry?.yawDegrees == nil)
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
        reference.person = nil  // détache la relation → person.references se met à jour
        modelContext.delete(reference)
        person.prototypeEmbedding = nil
        // Recalcule le prototype tout de suite (sinon les confiances des
        // cards restantes disparaissent jusqu'à la prochaine ouverture).
        Task { await refreshAnalysis() }
    }


    private func importReferences(_ items: [PhotosPickerItem]) async {
        isImporting = true
        defer { isImporting = false }

        var failures = 0
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                failures += 1
                continue
            }
            // Date de prise de vue : EXIF de l'original, repli PHAsset
            let captureDate = ImageProcessing.captureDate(from: data)
                ?? item.itemIdentifier.flatMap {
                    ImageLoader.fetchAssets(localIdentifiers: [$0])[$0]?.creationDate
                }
            guard insertReference(
                fromImageData: data,
                assetIdentifier: item.itemIdentifier,
                captureDate: captureDate
            ) else {
                failures += 1
                continue
            }
        }
        if failures > 0 {
            importError = "^[\(failures) photo](inflect: true) n'ont pas pu être importées."
        }
        await refreshAnalysis()
    }

    /// Photo prise à l'appareil : même pipeline que la photothèque.
    private func importCapturedImage(_ image: UIImage) async {
        isImporting = true
        defer { isImporting = false }

        guard let data = image.jpegData(compressionQuality: 0.9),
              insertReference(fromImageData: data, assetIdentifier: nil, captureDate: Date())
        else {
            importError = "La photo n'a pas pu être importée."
            return
        }
        await refreshAnalysis()
    }

    /// Redimensionne, crée la référence et invalide le prototype.
    private func insertReference(fromImageData data: Data, assetIdentifier: String?, captureDate: Date?) -> Bool {
        guard let imageData = ImageProcessing.downscaledJPEG(from: data, maxPixelSize: 1280),
              let thumbnailData = ImageProcessing.downscaledJPEG(from: data, maxPixelSize: 300, quality: 0.7)
        else { return false }

        let reference = ReferenceFace(
            assetLocalIdentifier: assetIdentifier,
            imageData: imageData,
            thumbnailData: thumbnailData,
            captureDate: captureDate
        )
        reference.person = person
        modelContext.insert(reference)
        person.prototypeEmbedding = nil  // les références ont changé
        return true
    }

    /// Calcule les embeddings des nouvelles références + met à jour le prototype.
    private func refreshAnalysis() async {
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
                    // scaledToFit : image entière visible, hauteur au ratio.
                    // Le conteneur épouse le ratio de l'image → le mapping
                    // de l'ovale (AspectFillMapper) reste exact.
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .overlay {
                            // Position du visage détecté (celui utilisé pour la reconnaissance)
                            if let geometry = reference.faceGeometry {
                                FaceOvalOverlay(geometry: geometry, imageSize: uiImage.size)
                            }
                        }
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .frame(height: 180)
                        .overlay { Image(systemName: "photo") }
                }
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topTrailing) {
                // suppression : pas de swipe possible en grille → bouton ✕
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .padding(5)
                        .background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.borderless)
                .padding(6)
                .accessibilityLabel("Supprimer cette photo de référence")
            }
            .overlay(alignment: .topLeading) {
                if isAnalyzing {
                    ProgressView()
                        .controlSize(.small)
                        .padding(6)
                        .background(.regularMaterial, in: Circle())
                        .padding(6)
                }
            }

            // Métadonnées compactes (2 colonnes → largeur réduite)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    confidenceLabel
                    Spacer()
                    Text(reference.displayDate, format: .dateTime.day().month(.twoDigits).year(.twoDigits))
                        .foregroundStyle(.secondary)
                }
                if let geometry = reference.faceGeometry {
                    HStack(spacing: 8) {
                        if let yaw = geometry.yawDegrees {
                            // rotation gauche/droite (yaw), 0° = de face
                            Label("\(yaw, format: .number.precision(.fractionLength(0)))°", systemImage: "rotate.3d")
                        }
                        if let uiImage, uiImage.size.height > 0 {
                            let tilt = geometry.tiltDegrees(imageAspectRatio: uiImage.size.width / uiImage.size.height)
                            Label("\(tilt, format: .number.precision(.fractionLength(0)))°", systemImage: "angle")
                        }
                        // centrage du visage dans la photo
                        Label("\(Int((geometry.centeringScore * 100).rounded())) %", systemImage: "scope")
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .font(.caption2)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contextMenu {
            Button("Supprimer", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }

    @ViewBuilder
    private var confidenceLabel: some View {
        if isAnalyzing {
            Label("Analyse…", systemImage: "hourglass")
                .foregroundStyle(.secondary)
        } else if reference.embedding == nil {
            Label("Pas de visage", systemImage: "exclamationmark.triangle.fill")
                .fontWeight(.semibold)
                .foregroundStyle(.yellow)
        } else if let confidence {
            let percent = Int((max(0, min(1, confidence)) * 100).rounded())
            Label("\(percent) %", systemImage: "checkmark.seal.fill")
                .fontWeight(.semibold)
                .foregroundStyle(color(forPercent: percent))
        } else {
            Label("—", systemImage: "checkmark.seal")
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

/// Visualisation du visage détecté, mappée sur l'affichage aspect-fill :
/// ovale du visage complet (la boîte Vision coupe le front → étendue vers
/// le haut), points sur les yeux, ovale sur la bouche — le tout incliné
/// selon la ligne des yeux.
struct FaceOvalOverlay: View {
    let geometry: ReferenceFaceGeometry
    let imageSize: CGSize

    var body: some View {
        GeometryReader { proxy in
            let container = proxy.size
            let box = AspectFillMapper.mapRect(
                geometry.boundingBox, imageSize: imageSize, containerSize: container
            )
            let angle = Angle(radians: eyeLineAngle)

            // Ovale du visage complet : la boîte Vision s'arrête aux sourcils
            // → hauteur ×1.4 recentrée vers le haut (front + menton), largeur
            // resserrée (ratio visage ≈ 0.78).
            Ellipse()
                .stroke(.orange, lineWidth: 2)
                .shadow(radius: 1)
                .frame(width: box.width * 0.92, height: box.height * 1.4)
                .rotationEffect(angle)
                .position(x: box.midX, y: box.midY - box.height * 0.12)

            // Yeux : un point par pupille
            ForEach([geometry.subjectLeftEye, geometry.subjectRightEye], id: \.x) { eye in
                let point = mapPoint(eye, in: container)
                Circle()
                    .fill(.orange)
                    .frame(width: 6, height: 6)
                    .shadow(radius: 1)
                    .position(point)
            }

            // Bouche : ovale sur les lèvres
            if let mouthCenter = geometry.mouthCenter, let mouthSize = geometry.mouthSize {
                let center = mapPoint(mouthCenter, in: container)
                let frame = AspectFillMapper.mapRect(
                    CGRect(origin: .zero, size: CGSize(width: mouthSize.width, height: mouthSize.height)),
                    imageSize: imageSize, containerSize: container
                )
                Ellipse()
                    .stroke(.orange, lineWidth: 1.5)
                    .shadow(radius: 1)
                    .frame(width: max(frame.width, 8), height: max(frame.height, 5))
                    .rotationEffect(angle)
                    .position(center)
            }
        }
        .allowsHitTesting(false)
    }

    private func mapPoint(_ normalized: CGPoint, in container: CGSize) -> CGPoint {
        let rect = AspectFillMapper.mapRect(
            CGRect(origin: normalized, size: .zero),
            imageSize: imageSize, containerSize: container
        )
        return rect.origin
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
