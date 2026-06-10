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
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Person.createdAt) private var people: [Person]

    @State private var selectedPerson: Person?
    @State private var sources: [SourcePhoto] = []
    @State private var settings = MontageSettings()
    @State private var isLoaded = false

    @State private var viewModel = MontageBuilderViewModel()
    @State private var isShowingPicker = false
    @State private var isShowingAlbumPicker = false
    @State private var isShowingSourceList = false
    @State private var isShowingResult = false
    @State private var permissionDenied = false
    /// Analyse des visages en cours après import : (fait, total). nil = aucune.
    @State private var analysisProgress: (done: Int, total: Int)?
    /// Écriture débouncée en attente (voir persist()).
    @State private var persistTask: Task<Void, Never>?
    /// Badge « n écartée(s) », calculé hors main thread.
    @State private var unrecognizedCount = 0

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

                if !sources.isEmpty {
                    Button {
                        isShowingSourceList = true
                    } label: {
                        HStack {
                            Label {
                                Text("^[\(sources.count) photo sélectionnée](inflect: true)")
                            } icon: {
                                Image(systemName: "list.bullet.rectangle")
                            }
                            .badge(unrecognizedCount > 0 ? "\(unrecognizedCount) écartée(s)" : nil)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.primary)
                }

                if let progress = analysisProgress {
                    HStack {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        Text("Analyse \(progress.done)/\(progress.total)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
            }

            MontageSettingsSection(
                settings: $settings,
                sources: sources,
                identity: selectedPerson?.identity
            )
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
        .navigationDestination(isPresented: $isShowingSourceList) {
            SourcePhotoListView(
                sources: $sources,
                settings: $settings,
                identity: selectedPerson?.identity
            )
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
        .onDisappear(perform: persistNow)
        .task {
            // Anciens projets : analyse les sources jamais analysées.
            await analyzePendingSources()
        }
        .onChange(of: selectedPerson) {
            persist()
            refreshUnrecognizedCount()
        }
        .onChange(of: sources) {
            persist()
            refreshUnrecognizedCount()
            // Couvre les ajouts faits depuis la liste (« + » photos/album) ;
            // analyzePendingSources est réentrant-safe (guard + boucle).
            Task { await analyzePendingSources() }
        }
        .onChange(of: settings) {
            persist()
            refreshUnrecognizedCount()
        }
        // L'app passe en arrière-plan (ou va être tuée) pendant que l'éditeur
        // est recouvert (liste des photos, tri Tinder…) : écrire tout de
        // suite — onDisappear ne suffit pas, il ne se déclenche pas dans ce cas.
        .onChange(of: scenePhase) {
            if scenePhase != .active { persistNow() }
        }
    }

    /// Recalcule le badge « n écartée(s) » hors du main thread (le matching
    /// par photo est trop coûteux pour un computed appelé à chaque render).
    private func refreshUnrecognizedCount() {
        guard let identity = selectedPerson?.identity else {
            unrecognizedCount = 0
            return
        }
        let snapshot = sources
        let threshold = settings.matchThreshold
        let minCentering = settings.effectiveMinCentering
        Task {
            unrecognizedCount = await Self.discardedCount(
                sources: snapshot, identity: identity,
                threshold: threshold, minCentering: minCentering
            )
        }
    }

    @concurrent
    nonisolated private static func discardedCount(
        sources: [SourcePhoto],
        identity: PersonIdentity,
        threshold: Float,
        minCentering: Double
    ) async -> Int {
        sources.count { source in
            guard source.analysis != nil else { return false }
            guard source.forceInclude != true else { return false }
            guard let best = source.bestMatch(identity: identity) else { return true }
            return best.score < threshold
                || best.face.geometry.centeringScore < minCentering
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

    /// Remplace la sélection en conservant les analyses des photos connues,
    /// puis ouvre la liste des photos : l'analyse s'y déroule en direct
    /// (spinner puis verdict photo par photo).
    private func replaceSources(with picked: [SourcePhoto]) {
        guard !picked.isEmpty else { return }
        let known = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.analysis) })
        sources = picked.map { source in
            var source = source
            source.analysis = known[source.id] ?? nil
            return source
        }
        isShowingSourceList = true  // l'analyse démarre via onChange(of: sources)
    }

    /// Détection + embeddings des photos pas encore analysées (à l'import,
    /// pour que la génération n'ait plus qu'à aligner et encoder).
    /// Réentrant-safe : une seule passe à la fois, et la boucle ramasse les
    /// photos ajoutées (depuis la liste) pendant qu'une analyse tournait.
    private func analyzePendingSources() async {
        guard analysisProgress == nil else { return }
        let firstPending = sources.filter { $0.analysis == nil }
        guard !firstPending.isEmpty else { return }
        analysisProgress = (0, firstPending.count)  // claim AVANT le defer
        defer { analysisProgress = nil }

        while true {
            let pending = sources.filter { $0.analysis == nil }
            guard !pending.isEmpty else { break }
            analysisProgress = (0, pending.count)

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
    }

    /// Charge l'état du projet (une seule fois — recharger un TimeFace).
    private func loadFromProject() {
        guard !isLoaded else { return }
        selectedPerson = project.person
        sources = project.sources
        settings = project.settings
        isLoaded = true
        refreshUnrecognizedCount()
    }

    /// Sauvegarde automatique, DÉBOUNCÉE : l'encodage JSON des sources
    /// (embeddings inclus — vite des Mo) se fait hors du main thread, et
    /// les mutations rapprochées (swipes successifs) ne déclenchent qu'une
    /// seule écriture — sinon chaque swipe gèle l'UI.
    private func persist() {
        guard isLoaded else { return }
        persistTask?.cancel()
        let sourcesSnapshot = sources
        let settingsSnapshot = settings
        persistTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await write(sources: sourcesSnapshot, settings: settingsSnapshot)
        }
    }

    /// Écriture immédiate (sortie de l'écran) : ne pas perdre un debounce en vol.
    private func persistNow() {
        guard isLoaded else { return }
        persistTask?.cancel()
        let sourcesSnapshot = sources
        let settingsSnapshot = settings
        persistTask = Task {
            await write(sources: sourcesSnapshot, settings: settingsSnapshot)
        }
    }

    private func write(sources: [SourcePhoto], settings: MontageSettings) async {
        let encoded = await Self.encode(sources: sources, settings: settings)
        project.person = selectedPerson
        project.sourcesData = encoded.sources
        project.settingsData = encoded.settings
        project.updatedAt = Date()
        // Commit explicite : l'autosave SwiftData n'écrit sur disque que sur
        // certains événements de cycle de vie — une app quittée depuis l'écran
        // de tri perdrait les décisions (photos retirées/forcées).
        try? modelContext.save()
    }

    /// Encodage JSON sur l'executor global — jamais sur le main thread.
    @concurrent
    nonisolated private static func encode(
        sources: [SourcePhoto],
        settings: MontageSettings
    ) async -> (sources: Data?, settings: Data?) {
        let encoder = JSONEncoder()
        return (try? encoder.encode(sources), try? encoder.encode(settings))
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
