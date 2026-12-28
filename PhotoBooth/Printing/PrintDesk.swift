import CoreGraphics
import Foundation

/// Makes each group's page, saves it, and sends it to the printer.
@MainActor
final class PrintDesk: PrintMaker {

    var onChange: (() -> Void)?

    private(set) var border: PrintLayout?
    /// The most recent page, for reprints.
    private(set) var lastPage: CGImage?
    private(set) var lastGroup = 0
    private(set) var problem: String?

    let printer: PhotoPrinter
    /// Called when the backlog has something new to show.
    var onArchiveChange: (() -> Void)?
    private(set) var archive: GroupArchive
    /// What each group said about sharing, and the newest group when the session opened.
    private(set) var answers: [Int: SharingAnswer] = [:]
    private(set) var newestGroup = 0
    /// The group in front of the camera now, if any. Its files are still changing.
    var groupInProgress: () -> Int? = { nil }
    private var folder: URL
    private var title = ""
    private var lastPreview: (layout: PrintLayout, title: String, day: String, page: PagePreview)?
    private var day = ""
    private var current = PrintLayout.plain(photos: 3)
    /// Working out the guides takes a moment, so keep each plain layout.
    private var plainLayouts: [Int: PrintLayout] = [:]
    /// Pages are made away from the main thread, so the screens stay smooth.
    private let queue = DispatchQueue(label: "photobooth.layout", qos: .userInitiated)

    init(printer: PhotoPrinter, session: BoothSession) {
        self.printer = printer
        folder = session.layoutsFolder
        archive = GroupArchive(session: session)
        printer.onChange = { [weak self] in self?.onChange?() }
        use(session)
    }

    // MARK: - Sessions and borders

    /// Each session keeps its own copy of its border, so it is still there when you
    /// reopen that session, even if the original file has moved.
    func use(_ session: BoothSession) {
        folder = session.layoutsFolder
        archive = GroupArchive(session: session)
        let groups = archive.groups()
        answers = Dictionary(uniqueKeysWithValues: groups.map { ($0.number, $0.answer) }).merging(archive.answers()) { $1 }
        newestGroup = max(groups.first?.number ?? 0, answers.keys.max() ?? 0)
        title = session.name
        day = PrintDesk.longDay(session.day)
        border = nil
        lastPage = nil
        problem = nil
        defer { onArchiveChange?() }
        if let data = try? Data(contentsOf: session.borderFile) {
            do {
                border = try PrintLayout.border(from: data)
            } catch {
                problem = "This session's border can't be used. \(error.localizedDescription)"
            }
        }
        onChange?()
    }

    func chooseBorder(_ file: URL, for session: BoothSession) throws {
        let data = try Data(contentsOf: file)
        // Check it first, so a bad file never replaces a good one.
        let layout = try PrintLayout.border(from: data)
        try data.write(to: session.borderFile, options: .atomic)
        border = layout
        problem = nil
        onChange?()
    }

    func removeBorder(for session: BoothSession) throws {
        if FileManager.default.fileExists(atPath: session.borderFile.path) {
            // The Trash, not gone for good, in case it was the only copy.
            try FileManager.default.trashItem(at: session.borderFile, resultingItemURL: nil)
        }
        border = nil
        problem = nil
        onChange?()
    }

    // MARK: - May we share these?

    /// Writes the answer down right away. The photos are labeled a moment later, away
    /// from the main thread, or when the group is done if they are still posing.
    func setAnswer(_ answer: SharingAnswer, group: Int) throws {
        try archive.recordAnswer(answer, group: group)
        answers[group] = answer
        if groupInProgress() != group { applyAnswer(group: group) }
        onArchiveChange?()
        onChange?()
    }

    func applyAnswer(group: Int) {
        guard answers[group] != nil else { return }
        let archive = self.archive
        queue.async { [weak self] in
            let failure = PrintDesk.apply(archive, group)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let failure { self.problem = failure }
                    self.onArchiveChange?()
                    self.onChange?()
                }
            }
        }
    }

    nonisolated private static func apply(_ archive: GroupArchive, _ group: Int) -> String? {
        do {
            try archive.applyAnswer(group: group)
            return nil
        } catch {
            return "Group \(group)'s sharing answer is written down, but not all of its photos could be labeled: "
                + error.localizedDescription
        }
    }

    // MARK: - PrintMaker

    func photoCount(chosen: Int) -> Int { layout(chosen).windows.count }

    func isStrip(chosen: Int) -> Bool { layout(chosen).page == .strip }

    /// True if the page that "Print Last Again" would print is a strip.
    var lastIsStrip: Bool { lastPage.map(PrintLayout.isStrip) ?? false }

    func preview(chosen: Int) -> PagePreview? {
        let layout = self.layout(chosen)
        // Drawing the page takes a moment, so keep it until something changes.
        if let made = lastPreview, made.layout === layout, made.title == title, made.day == day { return made.page }
        guard let image = layout.emptyPage(title: title, day: day) else { return nil }
        let page = PagePreview(image: image, windows: layout.windows)
        lastPreview = (layout, title, day, page)
        return page
    }

    func begin(chosen: Int) { current = layout(chosen) }

    func guide(forPhoto photo: Int) -> CGImage? {
        current.guides.indices.contains(photo - 1) ? current.guides[photo - 1] : nil
    }

    func finish(group: Int, photos: [CGImage?], done: @escaping @MainActor (CGImage?) -> Void) {
        let layout = current
        let folder = self.folder
        let archive = self.archive
        let title = self.title
        let day = self.day
        let name = String(format: "Group %03d layout", group)
        queue.async { [weak self] in
            let page = layout.compose(photos: photos, title: title, day: day)
            var failure: String?
            do {
                guard let page, let data = PrintLayout.jpeg(page) else { throw CocoaError(.fileWriteUnknown) }
                _ = try PhotoStore(folder: folder).save(data, fileExtension: "JPG", named: name)
            } catch {
                failure = "The photos are saved, but the finished page is not: \(error.localizedDescription)"
            }
            // The volunteer may have asked while the photos were being taken.
            failure = failure ?? PrintDesk.apply(archive, group)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.problem = failure
                    if let page {
                        self.lastPage = page
                        self.lastGroup = group
                    }
                    done(page)
                    self.onArchiveChange?()
                    self.onChange?()
                }
            }
        }
    }

    var hasPrinter: Bool { printer.name != nil }
    var canPrint: Bool { printer.name != nil && printer.report.problem == nil }

    /// Even if the printer needs attention, the Mac keeps the print in line and
    /// sends it when the printer is ready. So this only needs a printer to exist.
    @discardableResult
    func printLast(copies: Int) -> Bool {
        guard printer.name != nil, let lastPage, let sheet = PrintLayout.sheet(for: lastPage) else { return false }
        return send(sheet, group: lastGroup, what: "layout", copies: copies, isStrip: PrintLayout.isStrip(lastPage))
    }

    /// Prints a picture from the backlog. A photo is loaded away from the main
    /// thread, because the booth may be in the middle of a group.
    func print(_ file: URL, group: Int, what: String, copies: Int, done: @escaping @MainActor (Bool) -> Void) {
        let isLayout = what == "layout"
        let archive = self.archive
        queue.async { [weak self] in
            let picture = PhotoPreview.make(from: file, maxPixels: 2400)
            let sheet = picture.flatMap { isLayout ? PrintLayout.sheet(for: $0) : PrintLayout.fullPage($0) }
            let isStrip = isLayout && picture.map(PrintLayout.isStrip) == true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let sheet, self.hasPrinter else { return done(false) }
                    done(self.send(sheet, group: group, what: what, copies: copies, isStrip: isStrip, archive: archive))
                }
            }
        }
    }

    private func send(_ sheet: CGImage, group: Int, what: String, copies: Int, isStrip: Bool,
                      archive: GroupArchive? = nil) -> Bool {
        let worked = printer.send(sheet, copies: copies, title: "\(title), group \(group), \(what)", isStrip: isStrip)
        problem = worked ? nil : "The Mac could not send that print. In Settings > Printer, choose the printer again."
        if worked { (archive ?? self.archive).recordPrint(group: group, what: what, copies: copies) }
        onChange?()
        onArchiveChange?()
        return worked
    }

    /// A finished-looking page with the test family in it, to judge a border by.
    static func sample(_ layout: PrintLayout) -> CGImage? {
        layout.compose(photos: layout.windows.indices.map { TestPicture.makeFrame(seconds: Double($0) * 4) },
                       title: "Your event", day: "Today")
    }

    /// Prints the current layout with test pictures, to check the paper and edges.
    func printTestPage(chosen: Int) -> Bool {
        let layout = self.layout(chosen)
        let photos = layout.windows.indices.map { TestPicture.makeFrame(seconds: Double($0) * 4) }
        guard let page = layout.compose(photos: photos, title: title, day: day),
              let sheet = PrintLayout.sheet(for: page) else { return false }
        return printer.send(sheet, copies: 1, title: "Test page", isStrip: layout.page == .strip)
    }

    // MARK: - Helpers

    private func layout(_ chosen: Int) -> PrintLayout {
        if let border { return border }
        if let made = plainLayouts[chosen] { return made }
        let layout = PrintLayout.plain(photos: chosen)
        plainLayouts[chosen] = layout
        return layout
    }

    /// Turns 2026-12-26 into December 26, 2026.
    static func longDay(_ day: String) -> String {
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.dateFormat = "yyyy-MM-dd"
        guard let date = reader.date(from: day) else { return day }
        let writer = DateFormatter()
        writer.locale = Locale(identifier: "en_US")
        writer.dateFormat = "MMMM d, yyyy"
        return writer.string(from: date)
    }
}
