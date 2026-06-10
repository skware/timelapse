//
//  AlbumPickerView.swift
//  Timelapse
//
//  Import d'un album complet comme photos sources. Tout le travail PhotoKit
//  (listing, comptage, énumération) se fait hors du MainActor : la sheet
//  s'ouvre immédiatement, les comptes exacts arrivent au fil de l'eau.
//

import SwiftUI
import Photos

struct AlbumPickerView: View {
    var onPicked: ([SourcePhoto]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var albums: [AlbumInfo] = []
    @State private var isLoading = true
    @State private var importingAlbumID: String?
    @State private var searchText = ""

    /// Sendable : uniquement identifiant + métadonnées (la collection est
    /// re-fetchée par identifiant au moment de l'import).
    struct AlbumInfo: Identifiable, Sendable {
        let id: String
        let title: String
        let icon: String
        /// Collection générée par Photos (Récents, Selfies, Portraits…).
        let isSmart: Bool
        /// nil = comptage exact en cours.
        var imageCount: Int?
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Chargement des albums…")
                } else if albums.isEmpty {
                    ContentUnavailableView(
                        "Aucun album",
                        systemImage: "rectangle.stack",
                        description: Text("Créez des albums dans l'app Photos pour les importer ici d'un seul geste.")
                    )
                } else {
                    albumList
                }
            }
            .navigationTitle("Importer un album")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Rechercher un album")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(importingAlbumID != nil)
        .task {
            // Affichage immédiat (titres + comptes estimés)…
            albums = await Self.loadAlbumSummaries()
            isLoading = false
            // …puis comptes exacts (images uniquement), patchés un à un.
            for album in albums {
                let count = await Self.exactImageCount(albumID: album.id)
                if let index = albums.firstIndex(where: { $0.id == album.id }) {
                    albums[index].imageCount = count
                }
            }
        }
    }

    private var albumList: some View {
        List {
            let smart = filteredAlbums.filter(\.isSmart)
            let user = filteredAlbums.filter { !$0.isSmart }
            if !smart.isEmpty {
                Section("Collections de Photos") {
                    ForEach(smart) { albumRow($0) }
                }
            }
            if !user.isEmpty {
                Section("Mes albums") {
                    ForEach(user) { albumRow($0) }
                }
            }
        }
        .overlay {
            if filteredAlbums.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
    }

    private func albumRow(_ album: AlbumInfo) -> some View {
        Button {
            importAlbum(album)
        } label: {
            HStack {
                Label(album.title, systemImage: album.icon)
                Spacer()
                if importingAlbumID == album.id {
                    ProgressView()
                        .controlSize(.small)
                } else if let count = album.imageCount {
                    Text("^[\(count) photo](inflect: true)")
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
        }
        .disabled(album.imageCount == 0 || importingAlbumID != nil)
    }

    private func importAlbum(_ album: AlbumInfo) {
        importingAlbumID = album.id
        Task {
            let sources = await Self.loadSources(albumID: album.id)
            importingAlbumID = nil
            onPicked(sources)
            dismiss()
        }
    }

    /// Albums filtrés par la recherche (insensible casse/accents).
    private var filteredAlbums: [AlbumInfo] {
        guard !searchText.isEmpty else { return albums }
        return albums.filter { $0.title.localizedStandardContains(searchText) }
    }

    // MARK: - PhotoKit (hors MainActor)

    /// Collections intelligentes de Photos pertinentes pour des visages.
    /// (Les albums « Personnes » de Photos ne sont pas exposés aux apps.)
    nonisolated private static let smartSubtypes: [(PHAssetCollectionSubtype, String)] = [
        (.smartAlbumUserLibrary, "photo.on.rectangle.angled"),   // Récents (toute la photothèque)
        (.smartAlbumFavorites, "heart"),
        (.smartAlbumSelfPortraits, "person.crop.square"),        // Selfies
        (.smartAlbumDepthEffect, "person.and.background.dotted"),// Portraits
        (.smartAlbumRecentlyAdded, "clock"),
        (.smartAlbumLivePhotos, "livephoto"),
    ]

    /// Collections de Photos + albums utilisateur, avec compte ESTIMÉ
    /// (instantané ; NSNotFound → nil, le compte exact arrive ensuite).
    @concurrent
    nonisolated private static func loadAlbumSummaries() async -> [AlbumInfo] {
        var albums: [AlbumInfo] = []

        func info(_ collection: PHAssetCollection, icon: String, isSmart: Bool) -> AlbumInfo {
            AlbumInfo(
                id: collection.localIdentifier,
                title: collection.localizedTitle ?? "Album",
                icon: icon,
                isSmart: isSmart,
                imageCount: collection.estimatedAssetCount == NSNotFound
                    ? nil
                    : collection.estimatedAssetCount
            )
        }

        for (subtype, icon) in smartSubtypes {
            let result = PHAssetCollection.fetchAssetCollections(
                with: .smartAlbum, subtype: subtype, options: nil
            )
            result.enumerateObjects { collection, _, _ in
                albums.append(info(collection, icon: icon, isSmart: true))
            }
        }

        let userAlbums = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .any, options: nil
        )
        userAlbums.enumerateObjects { collection, _, _ in
            albums.append(info(collection, icon: "rectangle.stack", isSmart: false))
        }
        return albums
    }

    @concurrent
    nonisolated private static func exactImageCount(albumID: String) async -> Int {
        guard let collection = fetchCollection(albumID) else { return 0 }
        return imageAssets(of: collection).count
    }

    /// Toutes les images d'un album, converties en photos sources
    /// (ordre de l'album, dates de prise de vue).
    @concurrent
    nonisolated private static func loadSources(albumID: String) async -> [SourcePhoto] {
        guard let collection = fetchCollection(albumID) else { return [] }
        var sources: [SourcePhoto] = []
        imageAssets(of: collection).enumerateObjects { asset, index, _ in
            sources.append(SourcePhoto(
                id: asset.localIdentifier,
                creationDate: asset.creationDate,
                selectionIndex: index
            ))
        }
        return sources
    }

    nonisolated private static func fetchCollection(_ albumID: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(
            withLocalIdentifiers: [albumID], options: nil
        ).firstObject
    }

    nonisolated private static func imageAssets(of collection: PHAssetCollection) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        return PHAsset.fetchAssets(in: collection, options: options)
    }
}
