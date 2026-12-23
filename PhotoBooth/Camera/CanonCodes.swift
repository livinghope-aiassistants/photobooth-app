import Foundation

/// Canon refers to everything by number. These are the ones we use, with names.
enum CanonCode {
    // Things that can be read or changed (Canon calls them properties)
    static let batteryLevel: UInt32 = 0x0000_0008
    static let saveTo: UInt32 = 0x0000_000b
    static let liveViewOutput: UInt32 = 0x0000_0500
    static let liveViewMode: UInt32 = 0x0000_0501

    // Values for those properties
    static let saveToCardAndComputer: UInt32 = 3
    static let liveViewToComputer: UInt32 = 2
    static let batteryIsMainsPower: UInt32 = 0xffff_ffff

    // Commands
    static let stayAwake: UInt32 = 0x0000_0001
    static let pressShutter: UInt32 = 0x0000_0004
    static let shutterReleased: Int32 = 0
    static let shutterFullyPressed: Int32 = 3

    // News from the camera (Canon calls them events)
    static let allObjectEvents: UInt32 = 0x0000_0200
    static let photoReady: UInt32 = 0x0000_0208
    static let allStateEvents: UInt32 = 0x0000_0300
    static let cameraGone: UInt32 = 0x0000_0301
    static let aboutToSleep: UInt32 = 0x0000_0303
    static let captureError: UInt32 = 0x0000_0305
}

/// Turns Canon's error numbers into plain English.
enum CanonProblem {
    static let ok: UInt32 = 0
    static let busy: UInt32 = 0x81
    static let notReady: UInt32 = 0xA102

    /// Errors that mean the cable or camera is gone, so waiting won't help.
    static func meansDisconnected(_ code: UInt32) -> Bool {
        [0x80, 0x82, 0xC1, 0xC4, 0x2003].contains(code)
    }

    static func message(for code: UInt32) -> String {
        let text: String
        switch code {
        case 0x80, 0x82, 0xC1:
            text = "The camera is not responding. Check that it is on and the cable is firmly in."
        case 0xC4:
            text = "There is a USB problem. Try another cable, or plug straight into the Mac."
        case busy:
            text = "The camera is busy. Wait a moment, then try again."
        case 0xC0, 0xD0:
            text = "Another app is using the camera. Quit EOS Utility, Photos, Image Capture, "
                + "Lightroom and Capture One, then try again."
        case 0x2003:
            text = "The connection to the camera has closed."
        case 0x2021:
            text = "This version of Canon's SDK does not support this camera."
        case 0xA101:
            text = "The camera battery is too low."
        case 0x8D01:
            text = "The camera could not focus. Add light, or ask everyone to hold still, then try again."
        case 0x8D06:
            text = "Put a memory card in the camera. Photos are saved there too, as a backup."
        case 0x8D07:
            text = "The camera has a problem with its memory card."
        case 0x8D08:
            text = "The memory card is locked."
        case 0x8D0A:
            text = "The flash is still charging. Wait a moment, then try again."
        case 0x8D0B:
            text = "The camera does not detect a lens."
        case 0x8D0C, 0x8D0E:
            text = "The camera is in movie mode. Switch it to photo mode."
        default:
            text = "The camera reported a problem."
        }
        // The number helps when looking something up in Canon's manual.
        return "\(text) (Canon code 0x\(String(code, radix: 16, uppercase: true)))"
    }
}
