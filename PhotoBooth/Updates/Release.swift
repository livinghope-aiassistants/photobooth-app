import Foundation

/// A version of the app that GitHub has published.
struct Release: Equatable {
    /// Goes up by at least 1 with every version. Bigger means newer.
    let number: Int
    let notes: String
    let download: URL
    /// The file's fingerprint. See Updater.install.
    let sha256: String

    static let latest = URL(string: "https://api.github.com/repos/livinghope-aiassistants/photobooth-app/releases/latest")!
    /// The same facts, in a small file published with each version. GitHub limits how
    /// often everyone on one internet connection can ask the address above, together.
    /// This one doesn't have that limit.
    static let latestFile = URL(string: "https://github.com/livinghope-aiassistants/photobooth-app/releases/latest/download/version.json")!
    /// Downloads from anywhere else are refused.
    static let downloadsFolder = "https://github.com/livinghope-aiassistants/photobooth-app/releases/download/"
    static let fileName = "PhotoBooth-app.zip"

    /// Reads GitHub's answer. Nil if anything needed is missing or looks wrong.
    init?(json: Data) {
        guard let answer = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let tag = answer["tag_name"] as? String, tag.hasPrefix("build-"), let number = Int(tag.dropFirst(6)),
              let files = answer["assets"] as? [[String: Any]],
              let file = files.first(where: { $0["name"] as? String == Release.fileName }),
              let address = file["browser_download_url"] as? String, address.hasPrefix(Release.downloadsFolder),
              let download = URL(string: address),
              let digest = file["digest"] as? String, digest.hasPrefix("sha256:"), digest.count == 71 else { return nil }
        self.number = number
        self.download = download
        notes = (answer["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        sha256 = String(digest.dropFirst(7)).lowercased()
    }
}

/// Why an update didn't happen, in words that say what to do.
enum UpdateProblem: LocalizedError, Equatable {
    case offline, notPublished, damaged, wrongApp, notInstalled, notAllowed(String)

    var errorDescription: String? {
        switch self {
        case .offline:
            return "The app can't reach GitHub. Check the internet connection."
        case .notPublished:
            return "GitHub's answer didn't include a version this app can use. Try again later."
        case .damaged:
            return "The download didn't match the file GitHub published, so it was thrown away. Try again."
        case .wrongApp:
            return "The download isn't a newer OnThree, so it was thrown away."
        case .notInstalled:
            return "Drag OnThree into your Applications folder and open it from there. Then it can update itself."
        case .notAllowed(let details):
            return "macOS didn't let the app replace itself. Open System Settings > Privacy & Security > App Management, "
                + "turn on OnThree, then try again. You can also download the new version by hand. (\(details))"
        }
    }
}
