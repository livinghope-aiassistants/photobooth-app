import Foundation

/// The facts we need about one connected screen.
struct DisplayInfo: Equatable {
    /// Stays the same after unplugging and restarting, unlike the screen's position.
    let id: String
    let name: String
}

/// Which screen the operator picked for guests.
enum GuestChoice: Equatable {
    /// Nothing picked yet, so use the second screen if there is one.
    case automatic
    case display(id: String)
    /// An ordinary window, for testing with one screen.
    case previewWindow
}

/// Where the guest window should be right now.
enum GuestPlacement: Equatable {
    case fullScreen(displayID: String)
    case previewWindow
    case hidden(reason: String)
}

/// The rules for placing the guest window. They are kept apart from the window
/// code so that tests can check them without any screens attached.
enum GuestPlacementRules {

    /// - Parameter displays: Connected screens. The first is the one with the menu bar.
    static func placement(displays: [DisplayInfo], isMirrored: Bool,
                          choice: GuestChoice, isTurnedOn: Bool) -> GuestPlacement {
        guard isTurnedOn else {
            return .hidden(reason: "The guest screen is turned off.")
        }
        if isMirrored {
            return .hidden(reason: "Your screens are mirrored. In System Settings, open Displays "
                + "and set the second screen to Extended Display.")
        }

        switch choice {
        case .previewWindow:
            return .previewWindow

        case .automatic:
            if displays.count > 1 { return .fullScreen(displayID: displays[1].id) }
            return .previewWindow

        case .display(let id):
            guard displays.contains(where: { $0.id == id }) else {
                return .hidden(reason: "The guest screen is not connected. Reconnect it, or choose another one.")
            }
            // With one screen left, going full screen would cover the operator's controls.
            guard displays.count > 1 else {
                return .hidden(reason: "Only one screen is connected, so the guest screen is hidden.")
            }
            return .fullScreen(displayID: id)
        }
    }
}
