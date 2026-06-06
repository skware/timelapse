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

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if person.references.isEmpty {
                    ContentUnavailableView(
                        "Aucune photo de référence",
                        systemImage: "face.dashed",
                        description: Text("Ajoutez quelques photos où le visage de \(person.name) est bien visible. Elles servent à le reconnaître dans vos photos sources.")
                    )
                    .padding(.top, 40)
                } else {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(sortedReferences) { reference in
                            ReferenceThumbnail(
                                reference: reference,
                                isAnalyzing: isAnalyzing && reference.embedding == nil
                            )
                            .contextMenu {
                                Button("Supprimer", systemImage: "trash", role: .destructive) {
                                    deleteReference(reference)
                                }
                            }
                        }
                    }
                    .padding(.horizontal)

                    if hasUnusableReferences && !isAnalyzing {
                        Label(
                            "Aucun visage n'a été détecté sur les photos marquées ⚠️ — elles ne seront pas utilisées.",
                            systemImage: "info.circle"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                    }
                }
            }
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
    }

    private var sortedReferences: [ReferenceFace] {
        person.references.sorted { $0.addedAt < $1.addedAt }
    }

    private var hasUnusableReferences: Bool {
        person.references.contains { $0.embedding == nil }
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

private struct ReferenceThumbnail: View {
    let reference: ReferenceFace
    var isAnalyzing = false

    var body: some View {
        Group {
            if let data = reference.thumbnailData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay { Image(systemName: "photo") }
            }
        }
        .frame(minWidth: 100, minHeight: 100)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            if isAnalyzing {
                ProgressView()
                    .controlSize(.small)
                    .padding(4)
                    .background(.regularMaterial, in: Circle())
                    .padding(4)
            } else if reference.embedding == nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .shadow(radius: 2)
                    .padding(6)
            }
        }
    }
}
