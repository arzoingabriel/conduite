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
        guard let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: cacheKey)
        return image
    }

    static func thumb(for vehicle: Vehicle?) -> UIImage? {
        guard let vehicle else { return nil }
        return image(vehicle.thumbData ?? vehicle.photoData, key: vehicle.id.uuidString + "-t")
    }

    static func photo(for vehicle: Vehicle?) -> UIImage? {
        guard let vehicle else { return nil }
        return image(vehicle.photoData, key: vehicle.id.uuidString + "-p")
    }
}
