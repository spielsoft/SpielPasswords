#if os(iOS)
import SwiftUI
import UIKit

extension View {
    /// Covers the scene this view is the root of while the scene is not active (the app
    /// switcher, Control Center, the notification pull-down, an incoming call), so the
    /// system's snapshot of the app shows no records. Applied once to each scene's root view,
    /// where the scene is declared.
    func privacyCover() -> some View {
        modifier(PrivacyCover())
    }
}

/// An opaque screen over everything the scene shows. It is a window of its own, above the
/// scene's other windows, because a view laid over the root would sit under a sheet, which
/// UIKit presents above the root's content, and a sheet may hold typed passwords and, in
/// later slices, records. A window covers sheets, alerts, popovers, and the system's file
/// pickers alike, without each of them asking for a cover of its own.
private struct PrivacyCover: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var cover = CoverWindow()

    func body(content: Content) -> some View {
        content
            .background(SceneReader { cover.scene = $0 })
            .onChange(of: scenePhase, initial: true) { cover.isShown = scenePhase != .active }
    }
}

/// Holds the cover's window for one scene. Not observed: it only drives UIKit.
@MainActor
private final class CoverWindow {
    /// The scene the view is in; nil until the view has a window.
    var scene: UIWindowScene? {
        didSet {
            guard scene !== oldValue else { return }
            window = nil
            update()
        }
    }

    var isShown = false {
        didSet { update() }
    }

    private var window: UIWindow?

    private func update() {
        if !isShown {
            window?.isHidden = true
        } else if let scene {
            if window == nil {
                let cover = UIWindow(windowScene: scene)
                // Above alerts. The window is never made key, so it takes no focus from the
                // keyboard or from whatever it covers.
                cover.windowLevel = .alert + 1
                cover.rootViewController = UIHostingController(rootView: PrivacyCoverView())
                window = cover
            }
            window?.isHidden = false
        }
    }
}

/// What the cover shows: a plain system background with the app's name.
private struct PrivacyCoverView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("SpielPasswords")
                .font(.title2.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .accessibilityHidden(true)
    }
}

/// Reports the window scene its view is in, once the view has a window.
private struct SceneReader: UIViewRepresentable {
    let onChange: (UIWindowScene?) -> Void

    func makeUIView(context: Context) -> SceneView {
        let view = SceneView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SceneView, context: Context) {
        view.onChange = onChange
    }

    final class SceneView: UIView {
        var onChange: (UIWindowScene?) -> Void = { _ in }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onChange(window?.windowScene)
        }
    }
}
#endif
