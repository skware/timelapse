//
//  FramingPhotoPickerView.swift
//  Timelapse
//
//  Choix de la photo de référence du cadrage : grille des photos
//  sélectionnées où la personne est reconnue — un tap copie la position
//  et la taille de son visage comme cadrage du montage.
//

import SwiftUI

struct FramingPhotoPickerView: View {
    let sources: [SourcePhoto]
    let identity: PersonIdentity?
    @Binding var settings: MontageSettings
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 8)]

    /// Photos éligibles : un visage matché (nécessaire pour extraire le cadrage).
    private var eligibleSources: [SourcePhoto] {
        guard let identity else { return [] }
        return sources.filter { ReferenceFraming(source: $0, identity: identity) != nil }
    }

    var body: some View {
        NavigationStack {
            Group {
                if eligibleSources.isEmpty {
                    ContentUnavailableView(
                        "Aucune photo éligible",
                        systemImage: "viewfinder",
                        description: Text("Le cadrage se copie d'une photo où la personne est reconnue. Sélectionnez des photos et laissez l'analyse se terminer.")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(eligibleSources) { source in
                                photoCell(source)
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Photo de cadrage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func photoCell(_ source: SourcePhoto) -> some View {
        let match = identity.flatMap { source.bestMatch(identity: $0) }
        let isCurrent = settings.referenceFraming?.sourceID == source.id
        return Button {
            guard let identity,
                  let framing = ReferenceFraming(source: source, identity: identity) else { return }
            settings.referenceFraming = framing
            dismiss()
        } label: {
            SourceThumbnailView(assetIdentifier: source.id, faceGeometry: match?.face.geometry)
                .frame(minWidth: 110, minHeight: 110)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(.orange, lineWidth: 3)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.orange)
                            .background(.black.opacity(0.6), in: Circle())
                            .padding(6)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}
