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
    @State private var isShowingAlbumPicker = false
    @State private var isShowingResult = false
    @State private var permissionDenied = false
    /// Analyse des visages en cours après import : (fait, total). nil = aucune.
    @State private var analysisProgress: (done: Int, total: Int)?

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
                if sources.isEmpty {
                    Button {
                        requestLibraryAccess { isShowingPicker = true }
                    } label: {
                        Label("Choisir des photos", systemImage: "photo.on.rectangle.angled")
                    }
                    Button {
                        requestLibraryAccess { isShowingAlbumPicker = true }
                    } label: {
                        Label("Importer un album", systemImage: "rectangle.stack")
                    }
                }

                if let progress = analysisProgress {
                    HStack {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        Text("Analyse \(progress.done)/\(progress.total)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                } else if !sources.isEmpty {
                    NavigationLink {
                        SourcePhotoListView(
                            sources: $sources,
                            settings: $settings,
                            identity: selectedPerson?.identity
                        )
                    } label: {
                        Label {
                            Text("^[\(sources.count) photo sélectionnée](inflect: true)")
                        } icon: {
                            Image(systemName: "list.bullet.rectangle")
                        }
                        .badge(unrecognizedCount > 0 ? "\(unrecognizedCount) écartée(s)" : nil)
                    }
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
                        // run analyse ce qui manque → on persiste le résultat
                        sources = await viewModel.run(person: person, sources: sources, settings: settings)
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
                isShowingPicker = false
                replaceSources(with: picked)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $isShowingAlbumPicker) {
            AlbumPickerView { picked in
                replaceSources(with: picked)
            }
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
        .task {
            // Anciens projets : analyse les sources jamais analysées.
            await analyzePendingSources()
        }
        .onChange(of: selectedPerson) { persist() }
        .onChange(of: sources) { persist() }
        .onChange(of: settings) { persist() }
    }

    /// Nombre de photos analysées dont aucun visage ne dépasse le seuil
    /// pour la personne courante (elles seront écartées du montage).
    private var unrecognizedCount: Int {
        guard let identity = selectedPerson?.identity else { return 0 }
        return sources.count { source in
            guard source.analysis != nil else { return false }
            guard let best = source.bestMatch(identity: identity) else { return true }
            return best.score < settings.matchThreshold
        }
    }

    /// Demande l'accès photothèque puis exécute l'action (ou alerte).
    private func requestLibraryAccess(then action: @escaping @MainActor () -> Void) {
        Task {
            let status = await PhotoLibraryPermissions.ensureReadWrite()
            if status == .authorized || status == .limited {
                action()
            } else {
                permissionDenied = true
            }
        }
    }

    /// Remplace la sélection en conservant les analyses des photos connues.
    private func replaceSources(with picked: [SourcePhoto]) {
        guard !picked.isEmpty else { return }
        let known = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.analysis) })
        sources = picked.map { source in
            var source = source
            source.analysis = known[source.id] ?? nil
            return source
        }
        Task { await analyzePendingSources() }
    }

    /// Détection + embeddings des photos pas encore analysées (à l'import,
    /// pour que la génération n'ait plus qu'à aligner et encoder).
    private func analyzePendingSources() async {
        let pending = sources.filter { $0.analysis == nil }
        guard !pending.isEmpty, analysisProgress == nil else { return }
        analysisProgress = (0, pending.count)
        defer { analysisProgress = nil }

        // closure typée explicitement : la trailing closure combinée aux
        // paramètres par défaut fait échouer l'inférence en Swift 6
        let onProgress: @MainActor @Sendable (Int, Int) -> Void = { done, total in
            analysisProgress = (done, total)
        }
        let analyses = await FaceProcessingPipeline.shared.analyzeSources(pending, progress: onProgress)
        sources = sources.map { source in
            var source = source
            if source.analysis == nil { source.analysis = analyses[source.id] }
            return source
        }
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
