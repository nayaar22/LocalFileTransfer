import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct SendOptions {
    var convertHEIC = false
    var jpegQuality = 0.9
    var stripLocation = false
    var limitSize = false
    var maxMB = 9.0

    var needsImageWork: Bool { convertHEIC || limitSize }
    /// 1 Mo = 1 000 000 octets (marge de sécurité : respecte aussi la limite en Mio).
    var maxBytes: Int { Int(maxMB * 1_000_000) }
}

struct PreparedImage {
    let url: URL        // fichier temporaire à envoyer
    let shrunk: Bool    // true si la taille a été réduite pour respecter la limite
}

enum ImageConverter {
    private static let heicTypes: Set<String> = ["public.heic", "public.heif", "public.heics"]

    /// Prépare une image avant l'envoi. Renvoie nil si le fichier doit être envoyé tel quel
    /// (pas une image gérée, déjà assez légère, ou aucune option activée).
    static func prepare(of url: URL, options: SendOptions) throws -> PreparedImage? {
        guard options.needsImageWork,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let typeRef = CGImageSourceGetType(source) else { return nil }
        let type = typeRef as String
        let isHEIC = heicTypes.contains(type)
        let canShrink = isHEIC || type == "public.jpeg" || (type == "public.png" && !hasAlpha(source))
        let name = url.deletingPathExtension().lastPathComponent

        // 1) Image trop lourde : on réduit la qualité depuis l'original, jusqu'à approcher la limite.
        if options.limitSize, canShrink, fileSize(url) > options.maxBytes {
            return PreparedImage(url: try shrink(source: source, name: name, options: options), shrunk: true)
        }

        // 2) Conversion HEIC -> JPG classique.
        if options.convertHEIC, isHEIC {
            let jpg = try makeJPEGFromHEIC(source: source, name: name, options: options)
            if options.limitSize, fileSize(jpg) > options.maxBytes {
                try? FileManager.default.removeItem(at: jpg.deletingLastPathComponent())
                return PreparedImage(url: try shrink(source: source, name: name, options: options), shrunk: true)
            }
            return PreparedImage(url: jpg, shrunk: false)
        }
        return nil
    }

    // MARK: - Conversion HEIC -> JPG (métadonnées conservées)

    private static func makeJPEGFromHEIC(source: CGImageSource, name: String, options: SendOptions) throws -> URL {
        let dir = try makeTempDir()
        let dest = dir.appendingPathComponent(name + ".jpg")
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

    // MARK: - Réduction sous la limite de taille

    /// Recherche (dichotomie) du meilleur niveau de qualité JPEG dont le fichier reste <= limite,
    /// donc le plus proche possible de la limite. Si même la qualité minimale ne suffit pas,
    /// la résolution est réduite par paliers.
    private static func shrink(source: CGImageSource, name: String, options: SendOptions) throws -> URL {
        guard let full = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw UploadError.unreadable }
        var props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let drop: [CFString] = [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyPNGDictionary]
        for key in drop { props.removeValue(forKey: key) }
        if options.stripLocation { props.removeValue(forKey: kCGImagePropertyGPSDictionary) }

        var image = full
        var factor = 1.0
        while true {
            if let best = bestEncoding(image, props: props, maxBytes: options.maxBytes) {
                let dir = try makeTempDir()
                let dest = dir.appendingPathComponent(name + ".jpg")
                try best.write(to: dest)
                return dest
            }
            factor *= 0.85
            guard factor >= 0.2, let smaller = downscale(full, factor: factor) else {
                throw UploadError.tooLarge
            }
            image = smaller
        }
    }

    private static func bestEncoding(_ image: CGImage, props: [CFString: Any], maxBytes: Int) -> Data? {
        var lo = 0.1
        var hi = 1.0
        guard let floor = encode(image, props, lo), floor.count <= maxBytes else { return nil }
        var best = floor
        for _ in 0..<9 {
            let mid = (lo + hi) / 2
            guard let d = encode(image, props, mid) else { break }
            if d.count <= maxBytes {
                best = d
                lo = mid
                if d.count >= Int(Double(maxBytes) * 0.985) { break }   // assez proche de la limite
            } else {
                hi = mid
            }
        }
        return best
    }

    private static func encode(_ image: CGImage, _ props: [CFString: Any], _ quality: Double) -> Data? {
        return autoreleasepool { () -> Data? in
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
                return nil
            }
            var p = props
            p[kCGImageDestinationLossyCompressionQuality] = quality
            CGImageDestinationAddImage(dest, image, p as CFDictionary)
            return CGImageDestinationFinalize(dest) ? (data as Data) : nil
        }
    }

    private static func downscale(_ image: CGImage, factor: Double) -> CGImage? {
        let w = max(1, Int(Double(image.width) * factor))
        let h = max(1, Int(Double(image.height) * factor))
        func make(_ space: CGColorSpace) -> CGImage? {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()
        }
        if let space = image.colorSpace, let result = make(space) { return result }
        return make(CGColorSpaceCreateDeviceRGB())
    }

    // MARK: - Utilitaires

    private static func hasAlpha(_ source: CGImageSource) -> Bool {
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (props?[kCGImagePropertyHasAlpha] as? Bool) ?? false
    }

    private static func fileSize(_ url: URL) -> Int {
        return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
