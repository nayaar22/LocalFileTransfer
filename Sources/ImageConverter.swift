import Foundation
import ImageIO
import UniformTypeIdentifiers

struct SendOptions {
    var convertHEIC = false
    var jpegQuality = 0.9
    var stripLocation = false
}

enum ImageConverter {
    private static let heicTypes: Set<String> = ["public.heic", "public.heif", "public.heics"]

    /// Si `url` est une image HEIC/HEIF, renvoie un JPEG temporaire (métadonnées conservées :
    /// date, appareil, orientation, profil couleur). Sinon renvoie nil (fichier laissé tel quel).
    static func jpegCopyIfHEIC(of url: URL, options: SendOptions) throws -> URL? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let typeRef = CGImageSourceGetType(source) else { return nil }
        guard heicTypes.contains(typeRef as String) else { return nil }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = url.deletingPathExtension().lastPathComponent
        let dest = dir.appendingPathComponent(base + ".jpg")

        guard let destination = CGImageDestinationCreateWithURL(
            dest as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw UploadError.unreadable
        }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: options.jpegQuality]
        if options.stripLocation {
            props[kCGImageMetadataShouldExcludeGPS] = true
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: dir)
            throw UploadError.unreadable
        }
        return dest
    }
}
