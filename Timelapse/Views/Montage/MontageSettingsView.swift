//
//  MontageSettingsView.swift
//  Timelapse
//
//  Sections de réglages du montage (vitesse, ordre, format, cadrage).
//

import SwiftUI

struct MontageSettingsSection: View {
    @Binding var settings: MontageSettings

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

            Toggle("Fondu enchaîné", isOn: Binding(
                get: { settings.isCrossfadeEnabled },
                set: { settings.crossfade = $0 }
            ))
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
                Toggle("Zoom progressif", isOn: $settings.progressiveZoom)
                if !settings.progressiveZoom {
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
            }
        } header: {
            Text("Cadrage")
        } footer: {
            Text(footerText)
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
        } footer: {
            Text("Baissez le seuil si trop de photos sont écartées, augmentez-le si une autre personne est reconnue par erreur.")
        }
    }

    private var footerText: String {
        var parts: [String] = []
        if settings.referenceFraming != nil {
            parts.append("Toutes les photos adoptent le cadrage de la photo choisie dans la liste (position et taille du visage).")
        } else if settings.progressiveZoom {
            parts.append("L'image entière reste visible et le cadrage s'élargit progressivement au fil du montage, comme dans l'effet d'origine.")
        } else {
            parts.append("Cadrage constant : la loupe règle la taille du visage dans la frame.")
        }
        if settings.format == .gif {
            parts.append("Le GIF est limité à \(Int(MontageExporter.gifMaxSide)) px de côté pour garder un fichier raisonnable.")
            if settings.isCrossfadeEnabled {
                parts.append("Le fondu ajoute des images intermédiaires et alourdit le GIF.")
            }
        }
        return parts.joined(separator: " ")
    }
}
