//
//  TimeFaceEditorView.swift
//  Timelapse
//
//  Éditeur d'un TimeFace : personne, photos sources, réglages, génération.
//  Toute modification est sauvegardée automatiquement dans le projet.
//

import SwiftUI
import SwiftData
import Photos

struct TimeFaceEditorView: View {
    @Bindable var project: TimeFaceProject
    @Query(sort: \Person.createdAt) private var people: [Person]

    @State private var selectedPerson: Person?
    @State private var sources: [SourcePhoto] = []
    @State private var settings = MontageSettings()
    @State private var isLoaded = false

    @State private var viewModel = MontageBuilderViewModel()
    @State private var isShowingPicker = false
    @State private var isShowingResult = false
    @State private var permissionDenied = false

    var body: some View {
        Form {
            Section("Projet") {
                TextField("Nom du TimeFace", text: $project.name)
            }

            Section("Personne") {
                if people.isEmpty {
                    Label("Créez d'abord une personne dans l'onglet Personnes.", systemImage: "person.crop.circle.badge.plus")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else {
                    Picker("Visage à suivre", selection: $selectedPerson) {
                        Text("Choisir…").tag(Person?.none)
                        ForEach(people) { person in
                            Text(person.name).tag(Optional(person))
                        }
                    }
                }
                if let person = selectedPerson, person.references.isEmpty {
                    Label("Cette personne n'a pas encore de photo de référence.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Section("Photos sources") {
                Button {
                    Task {
                        let status = await PhotoLibraryPermissions.ensureReadWrite()
                        if status == .authorized || status == .limited {
                            isShowingPicker = true
                        } else {
                            permissionDenied = true
                        }
                    }
                } label: {
                    Label(
                        sources.isEmpty
                            ? "Sélectionner des photos"
                            : "^[\(sources.count) photo sélectionnée](inflect: true)",
                        systemImage: "photo.on.rectangle.angled"
                    )
                }
                if !sources.isEmpty {
                    Text("Le visage de la personne sera recherché dans chaque photo ; celles où il n'est pas reconnu seront écartées.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            MontageSettingsSection(settings: $settings)
        }
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        // Bouton toujours visible, avec la raison du blocage quand désactivé.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let reason = blockingReason {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button {
                    guard let person = selectedPerson else { return }
                    isShowingResult = true
                    Task {
                        await viewModel.run(person: person, sources: sources, settings: settings)
                    }
                } label: {
                    Label("Générer le montage", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(blockingReason != nil)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
        .sheet(isPresented: $isShowingPicker) {
            SourcePhotoPickerView { picked in
                if !picked.isEmpty {
                    sources = picked
                }
                isShowingPicker = false
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $isShowingResult) {
            MontageProgressView(viewModel: viewModel)
        }
        .alert("Accès à la photothèque refusé", isPresented: $permissionDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Autorisez l'accès aux photos dans Réglages > Confidentialité pour créer un montage.")
        }
        .onAppear(perform: loadFromProject)
        .onChange(of: selectedPerson) { persist() }
        .onChange(of: sources) { persist() }
        .onChange(of: settings) { persist() }
    }

    /// Charge l'état du projet (une seule fois — recharger un TimeFace).
    private func loadFromProject() {
        guard !isLoaded else { return }
        selectedPerson = project.person
        sources = project.sources
        settings = project.settings
        isLoaded = true
    }

    /// Sauvegarde automatique de toute modification dans le projet.
    private func persist() {
        guard isLoaded else { return }
        project.person = selectedPerson
        project.sources = sources
        project.settings = settings
        project.updatedAt = Date()
    }

    /// Raison pour laquelle « Générer » est indisponible (nil = prêt).
    private var blockingReason: String? {
        guard let person = selectedPerson else {
            return "Choisissez d'abord la personne à suivre."
        }
        if person.references.isEmpty {
            return "Ajoutez des photos de référence à \(person.name) dans l'onglet Personnes."
        }
        if sources.isEmpty {
            return "Sélectionnez les photos sources du montage."
        }
        if viewModel.phase.isRunning {
            return "Génération en cours…"
        }
        return nil
    }
}
