import Foundation

/// Canon's SDK, loaded from a folder on this Mac while the app runs.
///
/// Most apps have their libraries built in. We load this one instead, because its
/// license belongs to you: it stays on your Mac and never goes to GitHub.
final class CanonLibrary: @unchecked Sendable {

    let initializeSDK: CanonInitializeSDK
    let terminateSDK: CanonTerminateSDK
    let release: CanonRelease
    let getCameraList: CanonGetCameraList
    let getChildCount: CanonGetChildCount
    let getChildAtIndex: CanonGetChildAtIndex
    let getDeviceInfo: CanonGetDeviceInfo
    let openSession: CanonOpenSession
    let closeSession: CanonCloseSession
    let sendCommand: CanonSendCommand
    let getPropertyData: CanonGetPropertyData
    let setPropertyData: CanonSetPropertyData
    let setCapacity: CanonSetCapacity
    let createMemoryStream: CanonCreateMemoryStream
    let getPointer: CanonGetPointer
    let getLength: CanonGetLength
    let createEvfImageRef: CanonCreateEvfImageRef
    let downloadEvfImage: CanonDownloadEvfImage
    let getDirectoryItemInfo: CanonGetDirectoryItemInfo
    let download: CanonDownload
    let downloadComplete: CanonDownloadComplete
    let downloadCancel: CanonDownloadCancel
    let setObjectEventHandler: CanonSetObjectEventHandler
    let setCameraStateEventHandler: CanonSetCameraStateEventHandler

    enum LoadError: LocalizedError {
        case notFound
        case blocked(String)
        case missingFunction(String)

        var errorDescription: String? {
            switch self {
            case .notFound:
                return "To use the Canon, go to Settings > Camera and click Choose Canon SDK."
            case .blocked(let detail):
                return "Canon's SDK was found but macOS would not open it. \(detail)"
            case .missingFunction(let name):
                return "This version of Canon's SDK does not have \(name)."
            }
        }
    }

    /// True if Canon's SDK is somewhere the app looks.
    static var isInstalled: Bool { !searchPaths.isEmpty }

    /// Every copy of Canon's SDK on this Mac that the app can use, best first.
    static var searchPaths: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        // Canon's download has the piece we need inside EDSDK > Framework. So this
        // works whether you moved just that piece or the whole folder.
        let folders = ["Canon SDK/EDSDK.framework", "Canon SDK/Framework/EDSDK.framework",
                "Canon SDK/EDSDK/Framework/EDSDK.framework", "EDSDK/Framework/EDSDK.framework",
                "EDSDK/EDSDK.framework", "EDSDK.framework"]
            .map { home.appendingPathComponent($0) }
        // The one chosen in Settings > Camera comes first.
        return ([CanonInstaller.home.appendingPathComponent("EDSDK.framework")] + folders)
            .compactMap(CanonInstaller.program)
    }

    static func load(from paths: [URL] = searchPaths) throws -> CanonLibrary {
        guard let url = paths.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw LoadError.notFound
        }
        // dlopen is the system call that opens a library while an app is running.
        guard let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else {
            throw LoadError.blocked(dlerror().map { String(cString: $0) } ?? "")
        }
        return try CanonLibrary(handle: handle)
    }

    private init(handle: UnsafeMutableRawPointer) throws {
        /// Finds one function by name. dlsym only gives its address, so
        /// unsafeBitCast tells Swift which kind of function lives there.
        func find<Function>(_ name: String, as type: Function.Type) throws -> Function {
            guard let address = dlsym(handle, name) else { throw LoadError.missingFunction(name) }
            return unsafeBitCast(address, to: type)
        }
        initializeSDK = try find("EdsInitializeSDK", as: CanonInitializeSDK.self)
        terminateSDK = try find("EdsTerminateSDK", as: CanonTerminateSDK.self)
        release = try find("EdsRelease", as: CanonRelease.self)
        getCameraList = try find("EdsGetCameraList", as: CanonGetCameraList.self)
        getChildCount = try find("EdsGetChildCount", as: CanonGetChildCount.self)
        getChildAtIndex = try find("EdsGetChildAtIndex", as: CanonGetChildAtIndex.self)
        getDeviceInfo = try find("EdsGetDeviceInfo", as: CanonGetDeviceInfo.self)
        openSession = try find("EdsOpenSession", as: CanonOpenSession.self)
        closeSession = try find("EdsCloseSession", as: CanonCloseSession.self)
        sendCommand = try find("EdsSendCommand", as: CanonSendCommand.self)
        getPropertyData = try find("EdsGetPropertyData", as: CanonGetPropertyData.self)
        setPropertyData = try find("EdsSetPropertyData", as: CanonSetPropertyData.self)
        setCapacity = try find("EdsSetCapacity", as: CanonSetCapacity.self)
        createMemoryStream = try find("EdsCreateMemoryStream", as: CanonCreateMemoryStream.self)
        getPointer = try find("EdsGetPointer", as: CanonGetPointer.self)
        getLength = try find("EdsGetLength", as: CanonGetLength.self)
        createEvfImageRef = try find("EdsCreateEvfImageRef", as: CanonCreateEvfImageRef.self)
        downloadEvfImage = try find("EdsDownloadEvfImage", as: CanonDownloadEvfImage.self)
        getDirectoryItemInfo = try find("EdsGetDirectoryItemInfo", as: CanonGetDirectoryItemInfo.self)
        download = try find("EdsDownload", as: CanonDownload.self)
        downloadComplete = try find("EdsDownloadComplete", as: CanonDownloadComplete.self)
        downloadCancel = try find("EdsDownloadCancel", as: CanonDownloadCancel.self)
        setObjectEventHandler = try find("EdsSetObjectEventHandler", as: CanonSetObjectEventHandler.self)
        setCameraStateEventHandler = try find("EdsSetCameraStateEventHandler",
                                              as: CanonSetCameraStateEventHandler.self)
    }
}
