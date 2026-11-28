#if os(macOS)
import AppKit
import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import SwiftUI

/// One inline attempt, owned by its database session. The authentication cannot begin
/// until Apple's view is attached to a window, so there is no alert fallback during mount.
@MainActor
final class MacEmbeddedTouchIDRequest: Identifiable {
    let id = UUID()
    let authentication = TouchIDAuthentication()
    private var isMounted = false
    private var isCancelled = false
    private var isFinished = false
    private var mountWaiter: CheckedContinuation<Bool, Never>?

    func waitUntilMounted() async throws {
        guard !isCancelled else { throw TouchIDKeyStore.Failure.cancelled }
        if isMounted { return }
        let mounted = await withCheckedContinuation { mountWaiter = $0 }
        guard mounted, !isCancelled else { throw TouchIDKeyStore.Failure.cancelled }
    }

    fileprivate func mounted() {
        guard !isCancelled, !isFinished else { return }
        isMounted = true
        mountWaiter?.resume(returning: true)
        mountWaiter = nil
    }

    /// Success transfers the authenticated context to the unlock/share pipeline. Removing
    /// the inline view after success must not invalidate another database's key read.
    func finish() {
        isFinished = true
        mountWaiter?.resume(returning: false)
        mountWaiter = nil
    }

    func cancel() {
        guard !isFinished, !isCancelled else { return }
        isCancelled = true
        authentication.invalidate()
        mountWaiter?.resume(returning: false)
        mountWaiter = nil
    }
}

/// Apple's system-owned fingerprint presentation inside the locked database window.
struct MacEmbeddedTouchIDView: NSViewRepresentable {
    let request: MacEmbeddedTouchIDRequest

    func makeNSView(context: Context) -> Host {
        Host(request: request)
    }

    func updateNSView(_ nsView: Host, context: Context) {}

    static func dismantleNSView(_ nsView: Host, coordinator: ()) {
        nsView.request.cancel()
    }

    final class Host: NSView {
        let request: MacEmbeddedTouchIDRequest

        init(request: MacEmbeddedTouchIDRequest) {
            self.request = request
            super.init(frame: .zero)
            let authenticationView = request.authentication.makeEmbeddedView()
            authenticationView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(authenticationView)
            NSLayoutConstraint.activate([
                authenticationView.centerXAnchor.constraint(equalTo: centerXAnchor),
                authenticationView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { request.mounted() }
            else { request.cancel() }
        }
    }
}
#endif
