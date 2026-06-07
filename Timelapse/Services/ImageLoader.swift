//
//  ImageLoader.swift
//  Timelapse
//
//  Chargement borné en mémoire des photos de la photothèque,
//  toujours normalisées en orientation .up (source n°1 de bugs Vision sinon).
//

import Photos
import UIKit
import ImageIO
import UniformTypeIdentifiers

nonisolated enum ImageLoaderError: Error {
    case assetNotFound
    case loadFailed
}

nonisolated enum ImageLoader {

    /// Récupère les PHAsset correspondant aux identifiants, dans l'ordre demandé.
    static func fetchAssets(localIdentifiers: [String]) -> [String: PHAsset] {
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: localIdentifiers, options: nil)
        var result: [String: PHAsset] = [:]
        fetch.enumerateObjects { asset, _, _ in
            result[asset.localIdentifier] = asset
        }
        return result
    }

    /// Charge un CGImage orienté .up, côté long borné à `maxPixelSize`.
    /// `PHImageManager` respecte targetSize en aspect-fit → mémoire maîtrisée.
    static func loadCGImage(asset: PHAsset, maxPixelSize: CGFloat) async throws -> CGImage {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false

        let targetSize = CGSize(width: maxPixelSize, height: maxPixelSize)

        let image: UIImage = try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                // En .highQualityFormat le handler n'est appelé qu'une fois,
                // mais on ignore défensivement les versions dégradées.
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if degraded { return }
                if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: ImageLoaderError.loadFailed)
                }
            }
        }
        guard let normalized = normalizedUpCGImage(from: image) else {
            throw ImageLoaderError.loadFailed
        }
        return normalized
    }

    /// Rend l'image dans son orientation visuelle (.up) et retourne le CGImage.
    static func normalizedUpCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage {
            return cg
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = image.size
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.cgImage
    }
}

/// Helpers de redimensionnement à partir de Data (photos de référence via PhotosPicker).
nonisolated enum ImageProcessing {

    /// Décode `data`, applique l'orientation EXIF, borne le côté long à `maxPixelSize`,
    /// et ré-encode en JPEG. Utilise CGImageSource (pas de décodage pleine taille en RAM).
    static func downscaledJPEG(from data: Data, maxPixelSize: CGFloat, quality: CGFloat = 0.85) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,  // applique l'orientation EXIF
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return jpegData(from: cgImage, quality: quality)
    }

    static func jpegData(from cgImage: CGImage, quality: CGFloat = 0.85) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImageDestinationLossyCompressionQuality: quality
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Décode un JPEG stocké (déjà orienté .up) en CGImage.
    static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    /// Date de prise de vue depuis l'EXIF (DateTimeOriginal, repli TIFF).
    /// nil si la photo n'a pas de métadonnées de date.
    static func captureDate(from data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }

        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        guard let dateString = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
            ?? exif?[kCGImagePropertyExifDateTimeDigitized] as? String
            ?? tiff?[kCGImagePropertyTIFFDateTime] as? String
        else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"  // format EXIF standard
        return formatter.date(from: dateString)
    }
}
