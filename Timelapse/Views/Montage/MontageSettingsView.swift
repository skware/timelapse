//
//  MontageSettingsView.swift
//  Timelapse
//
//  Sections de réglages du montage (vitesse, ordre, format, cadrage).
//

import SwiftUI

struct MontageSettingsSection: View {
    @Binding var settings: MontageSettings
    /// Photos sources + identité de la personne (pour le choix de la photo
    /// de cadrage) — vides hors contexte TimeFace.
    var sources: [SourcePhoto] = []
    var identity: PersonIdentity? = nil

    @State private var isShowingFramingPicker = false

    var body: some View {
        Section("Réglages") {
            Picker("Format", selection: $settings.format) {
                Text("Vidéo (MP4)").tag(MontageSettings.ExportFormat.mp4)
                Text("GIF animé").tag(MontageSettings.ExportFormat.gif)
            }

            Picker("Ordre", selection: $settings.order) {
                Text("Chronologique").tag(MontageSettings.Order.chronological)
                Text("Ordre de la liste").tag(MontageSettings.Order.selection)
                Text("Optimisé (fluide)").tag(MontageSettings.Order.optimized)
            }

            VStack(alignment: .leading) {
                Text("Vitesse : \(settings.fps, format: .number.precision(.fractionLength(0))) images/s")
                Slider(value: $settings.fps, in: 1...12, step: 1)
            }

            Picker("Transition", selection: Binding(
                get: { settings.effectiveTransition },
                set: { settings.transition = $0 }
            )) {
                Text("Aucune").tag(MontageSettings.Transition.none)
                Text("Fondu").tag(MontageSettings.Transition.crossfade)
                Text("Morphing").tag(MontageSettings.Transition.morph)
            }
        }

        Section {
            if settings.referenceFraming != nil {
                HStack {
                    Label("Cadrage : photo de référence", systemImage: "viewfinder")
                    Spacer()
                    Button("Réinitialiser") {
                        settings.referenceFraming = nil
                    }
                    .font(.footnote)
                }
            } else {
                VStack(alignment: .leading) {
                    Text("Cadrage")
                    Slider(value: $settings.eyePercentage, in: 0.30...0.49, step: 0.01) {
                        Text("Cadrage")
                    } minimumValueLabel: {
                        Image(systemName: "plus.magnifyingglass")
                    } maximumValueLabel: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                }
            }
            Button {
                isShowingFramingPicker = true
            } label: {
                Label(
                    settings.referenceFraming == nil
                        ? "Choisir une photo de référence"
                        : "Changer la photo de référence",
                    systemImage: "person.crop.rectangle"
                )
            }
            .disabled(sources.isEmpty)
        } header: {
            Text("Cadrage")
        } footer: {
            Text(footerText)
        }
        .sheet(isPresented: $isShowingFramingPicker) {
            FramingPhotoPickerView(
                sources: sources,
                identity: identity,
                settings: $settings
            )
        }

        Section {
            VStack(alignment: .leading) {
                Text("Seuil de reconnaissance : \(settings.matchThreshold, format: .number.precision(.fractionLength(2)))")
                Slider(
                    value: Binding(
                        get: { Double(settings.matchThreshold) },
                        set: { settings.matchThreshold = Float($0) }
                    ),
                    in: 0.2...0.8, step: 0.05
                )
            }
            VStack(alignment: .leading) {
                let centering = settings.effectiveMinCentering
                Text(centering == 0
                    ? "Centrage minimum : désactivé"
                    : "Centrage minimum : \(Int((centering * 100).rounded())) %")
                Slider(
                    value: Binding(
                        get: { settings.effectiveMinCentering },
                        set: { settings.minCentering = $0 }
                    ),
                    in: 0...0.8, step: 0.05
                )
            }
        } footer: {
            Text("Baissez le seuil de reconnaissance si trop de photos sont écartées, augmentez-le si une autre personne est reconnue par erreur. Le centrage minimum écarte les photos au visage trop excentré (bords noirs après alignement).")
        }
    }

    private var footerText: String {
        var parts: [String] = []
        if settings.referenceFraming != nil {
            parts.append("Toutes les photos adoptent le cadrage de la photo choisie dans la liste (position et taille du visage).")
        } else {
            parts.append("La loupe règle la taille du visage dans la frame.")
        }
        if settings.effectiveTransition == .morph {
            parts.append("Morphing : le visage se déforme progressivement d'une photo à l'autre pendant le fondu.")
        }
        if settings.format == .gif {
            parts.append("Le GIF est limité à \(Int(MontageExporter.gifMaxSide)) px de côté pour garder un fichier raisonnable.")
            if settings.isCrossfadeEnabled {
                parts.append("Les transitions ajoutent des images intermédiaires et alourdissent le GIF.")
            }
        }
        return parts.joined(separator: " ")
    }
}
