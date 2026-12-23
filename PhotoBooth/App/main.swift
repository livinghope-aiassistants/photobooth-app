import AppKit

// main.swift is where every Mac app begins. It creates the app, hands control
// to AppDelegate, and then keeps running until you quit.

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)

    // NSApplication does not keep its delegate alive by itself, so we do.
    withExtendedLifetime(delegate) {
        app.run()
    }
}
