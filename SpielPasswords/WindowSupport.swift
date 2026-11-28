#if os(macOS)
import AppKit
import SpielPasswordsCore
import SwiftUI

/// A view that reports the `NSWindow` it is in. SwiftUI offers no hook for the two things
/// the database windows need from AppKit: a vote on closing, and the close itself.
private final class WindowHookView: NSView {
    var onWindow: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?(window)
    }
}

/// Calls `onWindow` with the window the view is in, when it joins the window and on every
/// update after.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = WindowHookView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let view = view as? WindowHookView else { return }
        view.onWindow = onWindow
        onWindow(view.window)
    }
}

/// Makes a database window's close ask its session first, and ends the session when the
/// window has closed (`DatabaseSession.canClose()`, `close()`).
///
/// ⌘W and the close button both reach `windowShouldClose(_:)`, the only place a close can
/// be refused. SwiftUI owns the window's delegate, so this one stands in front of it: it
/// answers `windowShouldClose(_:)` itself and passes every other message on to SwiftUI's.
struct CloseGuard: NSViewRepresentable {
    let session: DatabaseSession

    func makeCoordinator() -> Delegate { Delegate(session: session) }

    func makeNSView(context: Context) -> NSView {
        let view = WindowHookView()
        let delegate = context.coordinator
        view.onWindow = { delegate.attach(to: $0) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        // Also puts the guard back if SwiftUI has since set its own delegate again.
        context.coordinator.attach(to: view.window)
    }

    final class Delegate: NSObject, NSWindowDelegate {
        private let session: DatabaseSession
        private weak var window: NSWindow?
        private var closeObserver: NSObjectProtocol?
        /// The delegate SwiftUI set, which gets every message but the close request.
        /// Written and read on the main thread only.
        private nonisolated(unsafe) weak var swiftUIDelegate: AnyObject?

        init(session: DatabaseSession) {
            self.session = session
        }

        func attach(to window: NSWindow?) {
            guard let window else { return }
            if self.window !== window {
                self.window = window
                session.window = window
                let session = session
                closeObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.willCloseNotification, object: window, queue: .main
                ) { _ in
                    MainActor.assumeIsolated { session.close() }
                }
            }
            if window.delegate !== self {
                // When another guard is in front (the view was made anew, and its guard
                // attached before the old one went), take SwiftUI's delegate from it:
                // the old guard is about to be freed, and SwiftUI's delegate would be lost
                // with it, leaving messages like `windowDidResize:` with no one to answer.
                if let previous = window.delegate as? Delegate {
                    swiftUIDelegate = previous.swiftUIDelegate
                } else {
                    swiftUIDelegate = window.delegate
                }
                window.delegate = self
            }
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            session.endEdit()
            if session.hasUnwrittenChanges {
                // The question is a sheet on the window, answered later: this close is
                // refused, and the window is closed again once it is answered.
                session.resolveUnwrittenChanges { [weak self, weak sender] proceed in
                    guard proceed, let self, let sender, self.mayClose(sender) else { return }
                    sender.close()
                }
                return false
            }
            return mayClose(sender)
        }

        private func mayClose(_ sender: NSWindow) -> Bool {
            guard session.canClose() else { return false }
            if let other = swiftUIDelegate as? NSWindowDelegate,
                let answer = other.windowShouldClose?(sender)
            {
                return answer
            }
            return true
        }

        override nonisolated func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || swiftUIDelegate?.responds(to: selector) == true
        }

        override nonisolated func forwardingTarget(for selector: Selector!) -> Any? {
            if swiftUIDelegate?.responds(to: selector) == true { return swiftUIDelegate }
            return super.forwardingTarget(for: selector)
        }
    }
}

extension DatabaseSession {
    /// Asks what to do with changes that could not be written to the file before a quit, a
    /// window close, or a lock the owner chose: a sheet on the session's window says so and
    /// gives the last reason, with Save As…, Discard Changes, and Cancel. Save As… runs the
    /// Save panel and goes on only if it saved. Discard Changes drops the changes and goes
    /// on. Cancel stops. `completion(true)` means the quit, close, or lock may go on: there
    /// were no such changes, or they were saved elsewhere or discarded. Called with none, it
    /// completes at once.
    func resolveUnwrittenChanges(completion: @escaping (Bool) -> Void) {
        guard hasUnwrittenChanges else {
            completion(true)
            return
        }
        guard unwrittenChangesPrompt == nil else {
            completion(false)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Changes to “\(databaseURL.unlockName)” could not be saved."
        alert.informativeText = lastWriteFailure ?? ""
        alert.addButton(withTitle: "Save As…")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")
        unwrittenChangesPrompt = alert

        let answer: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else {
                completion(false)
                return
            }
            self.unwrittenChangesPrompt = nil
            switch response {
            case .alertFirstButtonReturn:
                completion(self.saveAs())
            case .alertSecondButtonReturn:
                self.discardUnwrittenChanges()
                completion(true)
            default:
                // Also a lock that came meanwhile, which took the question away
                // (`lock(reason:)`): the quit or close does not go on without an answer.
                completion(false)
            }
        }

        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }
}
#endif
