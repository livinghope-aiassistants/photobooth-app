import Foundation

/// What a group said when asked if their photos may be used for social media and
/// advertising. The words are what is written in the session's answers file.
enum SharingAnswer: String, CaseIterable, Sendable {
    /// Nobody has asked yet. That is not the same as a no, but treat it like one.
    case notAsked = "Not asked"
    case yes = "Yes"
    case no = "No"

    /// The words for a volunteer to say.
    static let question = "Are you OK if we use these photos for social media or advertising?"
}

/// One group of guests from a session, as found in the session's folder.
struct GroupRecord: Equatable {
    let number: Int
    /// The finished page. Nil if the group ended before it was made.
    var layout: URL?
    /// The single photos, in order.
    var photos: [URL] = []
    var time = Date.distantPast
    /// How many copies were sent to the printer. The Mac can't tell whether the
    /// paper actually came out.
    var copiesSent = 0
    var answer = SharingAnswer.notAsked

    /// Example: Group 007
    var name: String { String(format: "Group %03d", number) }
}

enum BacklogFilter: Int, CaseIterable {
    case all, notPrinted, okToPost, saidNo, notAsked

    var title: String {
        switch self {
        case .all: return "All groups"
        case .notPrinted: return "Not printed yet"
        case .okToPost: return "OK to post"
        case .saidNo: return "Said no"
        case .notAsked: return "Not asked yet"
        }
    }

    func includes(_ group: GroupRecord) -> Bool {
        switch self {
        case .all: return true
        case .notPrinted: return group.copiesSent == 0
        case .okToPost: return group.answer == .yes
        case .saidNo: return group.answer == .no
        case .notAsked: return group.answer == .notAsked
        }
    }
}

/// Reads a session's folder and turns the files back into groups.
///
/// The files are the only record. If you move or delete a photo in Finder, the
/// backlog simply shows what is there, with nothing out of step.
final class GroupArchive: @unchecked Sendable {
    // Everything here is set once, and each method reads the disk fresh.

    let session: BoothSession

    /// Writes an answer inside one photo. Tests can watch it instead.
    private let label: (SharingAnswer, URL) throws -> Void

    init(session: BoothSession, label: @escaping (SharingAnswer, URL) throws -> Void = PhotoLabel.write) {
        self.session = session
        self.label = label
    }

    /// Copies of the photos you may share go here, ready to post.
    var postFolder: URL { session.folder.appendingPathComponent("OK to post") }
    /// One line for each answer, with the time it was given.
    var answerLog: URL { session.folder.appendingPathComponent("Sharing answers.csv") }
    /// One line for each print, which also opens in Excel or Numbers.
    var printLog: URL { session.folder.appendingPathComponent("Print log.csv") }

    /// Every group, newest first.
    func groups() -> [GroupRecord] {
        var found: [Int: GroupRecord] = [:]
        for file in files(in: session.photosFolder) {
            guard let number = GroupArchive.groupNumber(of: file) else { continue }
            found[number, default: GroupRecord(number: number)].photos.append(file)
        }
        for file in files(in: session.layoutsFolder) {
            guard let number = GroupArchive.groupNumber(of: file) else { continue }
            found[number, default: GroupRecord(number: number)].layout = file
        }
        for number in Set(files(in: postFolder).compactMap(GroupArchive.groupNumber)) {
            // Groups marked before answers were written down.
            found[number]?.answer = .yes
        }
        for (number, answer) in answers() { found[number]?.answer = answer }
        for (number, copies) in copiesSent() { found[number]?.copiesSent = copies }

        return found.values.map { group in
            var group = group
            let dates = (group.photos + [group.layout].compactMap { $0 }).compactMap {
                try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
            group.time = dates.min() ?? .distantPast
            return group
        }.sorted { $0.number > $1.number }
    }

    /// Typing 1 finds groups 1, 10, 11 and so on.
    static func matching(_ groups: [GroupRecord], search: String, filter: BacklogFilter) -> [GroupRecord] {
        let digits = String(search.filter(\.isNumber).drop { $0 == "0" })
        return groups.filter { filter.includes($0) && (digits.isEmpty || String($0.number).hasPrefix(digits)) }
    }

    // MARK: - May we share these?

    /// Everyone's latest answer. Older answers stay in the file as a history.
    func answers() -> [Int: SharingAnswer] {
        guard let text = try? String(contentsOf: answerLog, encoding: .utf8) else { return [:] }
        var latest: [Int: SharingAnswer] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
            if parts.count >= 3, let group = Int(parts[1]), let answer = SharingAnswer(rawValue: String(parts[2])) {
                latest[group] = answer
            }
        }
        return latest
    }

    /// Adds a line such as: 2026-12-26 19:04:10,7,Yes
    func recordAnswer(_ answer: SharingAnswer, group: Int, date: Date = Date()) throws {
        let line = "\(GroupArchive.stamp(date)),\(group),\(answer.rawValue)\n"
        guard FileManager.default.fileExists(atPath: answerLog.path) else {
            return try Data(("Time,Group,OK for social media and advertising\n" + line).utf8).write(to: answerLog)
        }
        let log = try FileHandle(forWritingTo: answerLog)
        defer { try? log.close() }
        _ = try log.seekToEnd()
        try log.write(contentsOf: Data(line.utf8))
    }

    /// Makes the files match the answer: a label inside each photo, and copies in the
    /// "OK to post" folder only for a yes. It is safe to do again at any time.
    func applyAnswer(group: Int) throws {
        guard let answer = answers()[group] else { return }
        let isOurs = { (file: URL) in GroupArchive.groupNumber(of: file) == group }
        let pictures = (files(in: session.layoutsFolder) + files(in: session.photosFolder)).filter(isOurs)
        let retakes = files(in: PhotoStore(folder: session.photosFolder).retakesFolder).filter(isOurs)

        let manager = FileManager.default
        // Start by taking the old copies out, so that if anything goes wrong below,
        // nothing is left there that shouldn't be shared.
        for old in files(in: postFolder).filter(isOurs) {
            // These are only copies, so they can go without the Trash.
            try manager.removeItem(at: old)
        }
        for file in pictures + retakes { try label(answer, file) }
        guard answer == .yes else { return }
        try manager.createDirectory(at: postFolder, withIntermediateDirectories: true)
        for file in pictures {
            try manager.copyItem(at: file, to: postFolder.appendingPathComponent(file.lastPathComponent))
        }
    }

    // MARK: - Print log

    /// Adds a line such as: 2026-12-26 19:04:10,7,layout,2
    func recordPrint(group: Int, what: String, copies: Int, date: Date = Date()) {
        let line = "\(GroupArchive.stamp(date)),\(group),\(what),\(copies)\n"
        if let log = try? FileHandle(forWritingTo: printLog) {
            defer { try? log.close() }
            _ = try? log.seekToEnd()
            try? log.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(("Time,Group,What,Copies\n" + line).utf8).write(to: printLog)
        }
    }

    private func copiesSent() -> [Int: Int] {
        guard let text = try? String(contentsOf: printLog, encoding: .utf8) else { return [:] }
        var total: [Int: Int] = [:]
        // Excel may save the file with different line endings.
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
            if parts.count >= 4, let group = Int(parts[1]), let copies = Int(parts[3]) { total[group, default: 0] += copies }
        }
        return total
    }

    // MARK: - Helpers

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    static func groupNumber(of file: URL) -> Int? {
        let name = file.lastPathComponent
        guard name.hasPrefix("Group ") else { return nil }
        return Int(name.dropFirst(6).prefix { $0.isNumber })
    }

    private func files(in folder: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        return all.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
