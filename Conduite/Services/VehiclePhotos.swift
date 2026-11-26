import Foundation
import UIKit

/// Redimensionne une photo : image principale (≤ 1000 px) et miniature (≤ 240 px), en JPEG.
enum VehiclePhotoProcessor {
    static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxSide else { return image }
        let scale = maxSide / longest
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Rend transparent le fond blanc d'une photo détourée (voiture sur fond blanc) : en mode sombre, la voiture se
    /// pose sur la carte au lieu d'y afficher un rectangle blanc. Seul le blanc relié aux bords est retiré, jamais un
    /// reflet ou un chrome à l'intérieur de la voiture. Une photo à fond non blanc est renvoyée telle quelle.
    static func removingWhiteBackground(_ image: UIImage) -> UIImage {
        guard let source = image.cgImage else { return image }
        let width = source.width, height = source.height
        guard width > 4, height > 4 else { return image }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return image }

        func whiteness(_ index: Int) -> Int {
            Int(min(pixels[index * 4], pixels[index * 4 + 1], pixels[index * 4 + 2]))
        }
        let threshold = 236
        var removed = [Bool](repeating: false, count: width * height)
        var stack: [Int] = []
        func seed(_ index: Int) {
            if !removed[index], whiteness(index) >= threshold { stack.append(index) }
        }
        for x in 0..<width { seed(x); seed((height - 1) * width + x) }
        for y in 0..<height { seed(y * width); seed(y * width + width - 1) }
        guard !stack.isEmpty else { return image }

        while let index = stack.popLast() {
            if removed[index] { continue }
            removed[index] = true
            let x = index % width, y = index / width
            if x > 0 { seed(index - 1) }
            if x < width - 1 { seed(index + 1) }
            if y > 0 { seed(index - width) }
            if y < height - 1 { seed(index + width) }
        }

        for index in 0..<(width * height) {
            let base = index * 4
            if removed[index] {
                pixels[base] = 0; pixels[base + 1] = 0; pixels[base + 2] = 0; pixels[base + 3] = 0
                continue
            }
            // Lisière : un pixel clair collé au fond retiré devient à moitié transparent, sans halo blanc net.
            let x = index % width, y = index / width
            let touchesBackground = (x > 0 && removed[index - 1]) || (x < width - 1 && removed[index + 1])
                || (y > 0 && removed[index - width]) || (y < height - 1 && removed[index + width])
            if touchesBackground {
                let w = whiteness(index)
                if w > 170 {
                    let factor = max(0.0, min(1.0, Double(255 - w) / 85.0))
                    pixels[base] = UInt8(Double(pixels[base]) * factor)
                    pixels[base + 1] = UInt8(Double(pixels[base + 1]) * factor)
                    pixels[base + 2] = UInt8(Double(pixels[base + 2]) * factor)
                    pixels[base + 3] = UInt8(255 * factor)
                }
            }
        }

        let output: CGImage? = pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        guard let output else { return image }
        return UIImage(cgImage: output, scale: image.scale, orientation: image.imageOrientation)
    }

    static func process(_ data: Data) -> (photo: Data, thumb: Data)? {
        guard let image = UIImage(data: data),
              let photo = resized(image, maxSide: 1000).jpegData(compressionQuality: 0.82),
              let thumb = resized(image, maxSide: 240).jpegData(compressionQuality: 0.8) else { return nil }
        return (photo, thumb)
    }
}

struct PhotoCandidate: Identifiable, Equatable {
    var id: String { title }
    let title: String
    let thumbnailURL: URL
    /// Wikipédia (fr ou en) d'où provient la photo.
    let host: String

    var credit: String { "Wikipédia : \(title)" }
}

/// Recherche automatique d'une photo à partir du modèle exact, via l'API de Wikipédia
/// (image principale de l'article du modèle). Seul le nom du modèle est envoyé, jamais une position.
enum VehiclePhotoFinder {
    private static let userAgent = "Conduite/1.0 (application personnelle)"

    /// Lecture d'une réponse de l'API : les articles avec image, dans l'ordre de pertinence.
    static func parse(_ data: Data, host: String) -> [PhotoCandidate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let query = root["query"] as? [String: Any],
              let pages = query["pages"] as? [String: Any] else { return [] }
        return pages.values.compactMap { $0 as? [String: Any] }
            .sorted { (($0["index"] as? Int) ?? 99) < (($1["index"] as? Int) ?? 99) }
            .compactMap { page -> PhotoCandidate? in
                guard let title = page["title"] as? String,
                      let thumbnail = page["thumbnail"] as? [String: Any],
                      let source = thumbnail["source"] as? String,
                      let url = URL(string: source) else { return nil }
                return PhotoCandidate(title: title, thumbnailURL: url, host: host)
            }
    }

    static func searchURL(model: String, host: String) -> URL? {
        var components = URLComponents(string: "https://\(host)/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: model),
            URLQueryItem(name: "gsrnamespace", value: "0"),
            URLQueryItem(name: "gsrlimit", value: "4"),
            URLQueryItem(name: "prop", value: "pageimages"),
            URLQueryItem(name: "piprop", value: "thumbnail"),
            URLQueryItem(name: "pithumbsize", value: "900"),
            URLQueryItem(name: "redirects", value: "1")
        ]
        return components?.url
    }

    /// Jusqu'à 4 propositions, en français d'abord puis en anglais.
    static func search(model: String) async throws -> [PhotoCandidate] {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 3 else { return [] }
        for host in ["fr.wikipedia.org", "en.wikipedia.org"] {
            guard let url = searchURL(model: name, host: host) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: request)
            let found = parse(data, host: host)
            if !found.isEmpty { return found }
        }
        return []
    }

    static func download(_ candidate: PhotoCandidate) async throws -> Data {
        var request = URLRequest(url: candidate.thumbnailURL)
        request.timeoutInterval = 30
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        return data
    }
}

/// Images décodées une seule fois : les listes restent fluides.
enum VehicleImageCache {
    private static let cache = NSCache<NSString, UIImage>()

    private static func image(_ data: Data?, key: String) -> UIImage? {
        guard let data else { return nil }
        let cacheKey = "\(key)-\(data.count)" as NSString
        if let cached = cache.object(forKey: cacheKey) { return cached }
        guard let decoded = UIImage(data: data) else { return nil }
        let image = VehiclePhotoProcessor.removingWhiteBackground(decoded)
        cache.setObject(image, forKey: cacheKey)
        return image
    }

    /// Aperçu d'une photo en cours de choix (détourée comme les autres).
    static func draft(_ data: Data?) -> UIImage? { image(data, key: "draft") }

    static func thumb(for vehicle: Vehicle?) -> UIImage? {
        guard let vehicle else { return nil }
        return image(vehicle.thumbData ?? vehicle.photoData, key: vehicle.id.uuidString + "-t")
    }

    static func photo(for vehicle: Vehicle?) -> UIImage? {
        guard let vehicle else { return nil }
        return image(vehicle.photoData, key: vehicle.id.uuidString + "-p")
    }
}
