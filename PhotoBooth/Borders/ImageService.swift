import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why OpenAI couldn't make a picture, in words that say what to do next.
enum ImageServiceProblem: LocalizedError, Equatable {
    case badKey, needsVerification, noCredit, tooBusy, notAllowed, offline, tooSlow, noPicture
    case other(String)

    var errorDescription: String? {
        switch self {
        case .badKey:
            return "OpenAI didn't accept the key. In Settings > ChatGPT, paste it again or make a new one."
        case .needsVerification:
            return "OpenAI won't let this account make pictures yet. It may need Organization Verification in your "
                + "OpenAI API settings."
        case .noCredit:
            return "The OpenAI API account has no credit left. Add some in its billing settings. A ChatGPT "
                + "subscription doesn't cover this."
        case .tooBusy:
            return "OpenAI is busy right now. Wait a minute, then try again."
        case .notAllowed:
            return "OpenAI's safety rules blocked this description. Change the wording, then try again. "
                + "Famous characters and brands are often blocked."
        case .offline:
            return "This Mac can't reach OpenAI. Check the internet connection."
        case .tooSlow:
            return "OpenAI took too long to answer. Try again. You may still be charged for this try."
        case .noPicture:
            return "OpenAI answered, but without a picture. Try again."
        case .other(let words):
            return "OpenAI couldn't make the picture. It said: \(words)"
        }
    }
}

/// Sends the prompt and layout guide to OpenAI, and gets a picture back.
///
/// This uses OpenAI's "API", the way one program asks another for something. Think
/// of a waiter: you hand over an order in an agreed form, and food comes back.
///
/// Only the prompt and a blank layout guide are ever sent. Guests' photos are not.
struct ImageService {

    static let address = URL(string: "https://api.openai.com/v1/images/edits")!
    /// If OpenAI retires this model, change the name here.
    static let model = "gpt-image-2.6-sunburst"

    var session = URLSession.shared

    func makeArt(prompt: String, guide: Data, spots: PhotoSpots, key: String) async throws -> Data {
        let request = ImageService.request(prompt: prompt, guide: guide, spots: spots, key: key)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw error.code == .timedOut ? ImageServiceProblem.tooSlow : ImageServiceProblem.offline
        }
        return try ImageService.picture(from: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func request(prompt: String, guide: Data, spots: PhotoSpots, key: String,
                        boundary: String = "PhotoBooth-\(UUID().uuidString)") -> URLRequest {
        var request = URLRequest(url: address)
        request.httpMethod = "POST"
        // Detailed pictures can take a couple of minutes.
        request.timeoutInterval = 240
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        // "Multipart" packs words and a file into one message, with the same marker
        // line between each part.
        var body = Data()
        func add(_ text: String) { body.append(Data(text.utf8)) }
        let size = spots.requestSize
        let fields = [("model", model), ("prompt", prompt), ("size", "\(size.width)x\(size.height)"),
                      ("quality", "medium"), ("background", "opaque"), ("output_format", "png"), ("n", "1")]
        for (name, value) in fields {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"guide.png\"\r\n")
        add("Content-Type: image/png\r\n\r\n")
        body.append(guide)
        add("\r\n--\(boundary)--\r\n")
        request.httpBody = body
        return request
    }

    /// Reads OpenAI's answer. It is JSON, a text format of names and values, with
    /// the picture inside written as a very long string of letters.
    static func picture(from data: Data, status: Int) throws -> Data {
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let error = answer?["error"] as? [String: Any]
            throw problem(status: status, code: error?["code"] as? String ?? "", words: error?["message"] as? String ?? "")
        }
        guard let first = (answer?["data"] as? [[String: Any]])?.first,
              let text = first["b64_json"] as? String, let picture = Data(base64Encoded: text) else {
            throw ImageServiceProblem.noPicture
        }
        return picture
    }

    static func problem(status: Int, code: String, words: String) -> ImageServiceProblem {
        if code == "moderation_blocked" { return .notAllowed }
        if code == "insufficient_quota" || code == "billing_hard_limit_reached" { return .noCredit }
        switch status {
        case 401: return .badKey
        case 403: return .needsVerification
        case 429, 500...599: return .tooBusy
        default: return .other(words.isEmpty ? "error \(status)" : String(words.prefix(200)))
        }
    }
}
