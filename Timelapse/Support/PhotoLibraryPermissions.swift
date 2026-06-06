//
//  PhotoLibraryPermissions.swift
//  Timelapse
//

import Photos

nonisolated enum PhotoLibraryPermissions {
    /// Demande (si nécessaire) l'accès lecture/écriture à la photothèque.
    static func ensureReadWrite() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current == .notDetermined else { return current }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    static var hasReadAccess: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }
}
