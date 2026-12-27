import AppKit

/// Prints through macOS, so any printer that works with the Mac works here.
///
/// You set it up once in the normal Mac print window. The app remembers those
/// choices and reuses them, so no window ever appears during an event.
@MainActor
final class MacPrinter: PhotoPrinter {

    var onChange: (() -> Void)?
    private(set) var report = PrinterReport()

    private let saved: UserDefaults
    private let nameKey = "printerName"
    /// Strips can have a second set of choices, saved under these names plus "Strips".
    private let settingsKey = "printerSettings"
    private let paperKey = "printerPaper"
    private var timer: Timer?
    private let queue = DispatchQueue(label: "photobooth.printer", qos: .utility)

    var name: String? { saved.string(forKey: nameKey) }

    init(saved: UserDefaults = .standard) {
        self.saved = saved
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPrinter() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        checkPrinter()
    }

    // MARK: - Setup

    /// True if strips have settings of their own. Otherwise they use the usual ones.
    var hasStripSettings: Bool { saved.string(forKey: nameKey + "Strips") != nil }

    func forgetStripSettings() {
        for key in [nameKey, settingsKey, paperKey] { saved.removeObject(forKey: key + "Strips") }
        onChange?()
    }

    func setUp(forStrips: Bool = false) {
        let info = makeInfo(forStrips: forStrips) ?? NSPrintInfo()
        let panel = NSPrintPanel()
        panel.options = [.showsPaperSize, .showsPageSetupAccessory]
        panel.jobStyleHint = .photo
        panel.setDefaultButtonTitle("Use These Settings")
        guard panel.runModal(with: info) == NSApplication.ModalResponse.OK.rawValue else { return }
        remember(info, forStrips: forStrips)
    }

    func remember(_ info: NSPrintInfo, forStrips: Bool = false) {
        let ending = forStrips ? "Strips" : ""
        saved.set(info.printer.name, forKey: nameKey + ending)
        saved.set(MacPrinter.data(settings: info), forKey: settingsKey + ending)
        saved.set(MacPrinter.data(paper: info), forKey: paperKey + ending)
        report = PrinterReport()
        checkPrinter()
        onChange?()
    }

    /// Rebuilds the choices from the print window. Nil if the printer is missing.
    func makeInfo(forStrips: Bool = false) -> NSPrintInfo? {
        let ending = forStrips && hasStripSettings ? "Strips" : ""
        guard let name = saved.string(forKey: nameKey + ending), let printer = NSPrinter(name: name) else { return nil }
        let info = NSPrintInfo()
        info.printer = printer

        // Paper type, borderless, quality and so on differ for every printer. macOS
        // packs them into data that we store without needing to understand it.
        if let data = saved.data(forKey: settingsKey + ending) {
            var settings: PMPrintSettings?
            if PMPrintSettingsCreateWithDataRepresentation(data as CFData, &settings) == noErr, let settings {
                PMCopyPrintSettings(settings, MacPrinter.settings(of: info))
                PMRelease(PMObject(settings))
                info.updateFromPMPrintSettings()
            }
        }
        if let data = saved.data(forKey: paperKey + ending) {
            var format: PMPageFormat?
            if PMPageFormatCreateWithDataRepresentation(data as CFData, &format) == noErr, let format {
                PMCopyPageFormat(format, MacPrinter.format(of: info))
                PMRelease(PMObject(format))
                info.updateFromPMPageFormat()
            }
        }
        return info
    }

    private static func settings(of info: NSPrintInfo) -> PMPrintSettings {
        PMPrintSettings(info.pmPrintSettings())
    }

    private static func format(of info: NSPrintInfo) -> PMPageFormat {
        PMPageFormat(info.pmPageFormat())
    }

    private static func data(settings info: NSPrintInfo) -> Data? {
        var data: Unmanaged<CFData>?
        guard PMPrintSettingsCreateDataRepresentation(settings(of: info), &data, kPMDataFormatXMLDefault) == noErr
        else { return nil }
        return data?.takeRetainedValue() as Data?
    }

    private static func data(paper info: NSPrintInfo) -> Data? {
        var data: Unmanaged<CFData>?
        guard PMPageFormatCreateDataRepresentation(format(of: info), &data, kPMDataFormatXMLDefault) == noErr
        else { return nil }
        return data?.takeRetainedValue() as Data?
    }

    // MARK: - Printing

    func send(_ sheet: CGImage, copies: Int, title: String, isStrip: Bool) -> Bool {
        guard let info = makeInfo(forStrips: isStrip) else { return false }
        info.leftMargin = 0
        info.rightMargin = 0
        info.topMargin = 0
        info.bottomMargin = 0
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .spool
        info.dictionary()[NSPrintInfo.AttributeKey.copies] = max(1, copies)

        let operation = NSPrintOperation(view: SheetView(sheet: sheet, paper: info.paperSize), printInfo: info)
        operation.jobTitle = title
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        // "Spooling" hands the page to macOS, which feeds the printer by itself.
        let worked = operation.run()
        checkPrinter()
        return worked
    }

    // MARK: - Is the printer all right?

    /// Asks macOS about the printer every few seconds, away from the main thread.
    private func checkPrinter() {
        guard let name else { return }
        guard let printer = NSPrinter(name: name), let id = MacPrinter.systemID(of: printer) else {
            var missing = PrinterReport()
            missing.problem = "The printer \(name) is not set up on this Mac."
            update(missing)
            return
        }
        queue.async { [weak self] in
            let report = PrinterReport(options: MacPrinter.run("/usr/bin/lpoptions", ["-p", id]),
                                       jobs: MacPrinter.run("/usr/bin/lpstat", ["-o", id]))
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.update(report) }
            }
        }
    }

    private func update(_ newReport: PrinterReport) {
        guard newReport != report else { return }
        report = newReport
        onChange?()
    }

    /// macOS shows a friendly printer name but uses a plainer one inside.
    private static func systemID(of printer: NSPrinter) -> String? {
        let info = NSPrintInfo()
        info.printer = printer
        var current: PMPrinter?
        guard PMSessionGetCurrentPrinter(PMPrintSession(info.pmPrintSession()), &current) == noErr, let current
        else { return nil }
        return PMPrinterGetID(current)?.takeUnretainedValue() as String?
    }

    nonisolated private static func run(_ command: String, _ arguments: [String]) -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// One piece of paper with the sheet drawn on it.
private final class SheetView: NSView {

    private let sheet: CGImage

    init(sheet: CGImage, paper: NSSize) {
        self.sheet = sheet
        super.init(frame: NSRect(origin: .zero, size: paper))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SheetView is only created in code")
    }

    /// Without this, a rounding error could push a blank second page out.
    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: 1)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect { bounds }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // 300 dots per inch, and 72 points per inch
        let size = CGSize(width: CGFloat(sheet.width) * 72 / 300, height: CGFloat(sheet.height) * 72 / 300)
        let place = PrintMath.placement(sheet: size, paper: bounds.size)
        context.interpolationQuality = .high
        if place.isTurned {
            context.translateBy(x: place.rect.maxX, y: place.rect.minY)
            context.rotate(by: .pi / 2)
            context.draw(sheet, in: CGRect(x: 0, y: 0, width: place.rect.height, height: place.rect.width))
        } else {
            context.draw(sheet, in: place.rect)
        }
    }
}
