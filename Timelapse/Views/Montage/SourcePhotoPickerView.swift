//
//  SourcePhotoPickerView.swift
//  Timelapse
//
//  PHPickerViewController wrappé pour SwiftUI. Configuré avec la photothèque
//  partagée afin d'obtenir les assetIdentifier → PHAsset.creationDate
//  (PhotosPicker/Transferable ne fournit pas de date fiable).
//

import SwiftUI
import PhotosUI
import Photos

struct SourcePhotoPickerView: UIViewControllerRepresentable {
    /// Photos déjà sélectionnées, pré-cochées dans le picker.
    var preselectedIdentifiers: [String] = []
    var onPicked: ([SourcePhoto]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 0       // illimité
        configuration.selection = .ordered     // conserve l'ordre de sélection
        configuration.preselectedAssetIdentifiers = preselectedIdentifiers
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPicked: ([SourcePhoto]) -> Void

        init(onPicked: @escaping ([SourcePhoto]) -> Void) {
            self.onPicked = onPicked
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            let identifiers = results.compactMap(\.assetIdentifier)
            let assets = ImageLoader.fetchAssets(localIdentifiers: identifiers)
            let sources = identifiers.enumerated().map { index, identifier in
                SourcePhoto(
                    id: identifier,
                    creationDate: assets[identifier]?.creationDate,
                    selectionIndex: index
                )
            }
            picker.dismiss(animated: true)
            onPicked(sources)
        }
    }
}
