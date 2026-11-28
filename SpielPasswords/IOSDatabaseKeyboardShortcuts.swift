#if os(iOS)
import SwiftUI
import UIKit

/// File actions belong to the scene that owns the importer and new-database sheet.
struct IOSDatabaseFileActions {
    let isEnabled: Bool
    var blocksSessionCommands = false
    let newDatabase: () -> Void
    let openDatabase: () -> Void
}

/// Shared only inside one scene, including its sheets. A presentation such as About
/// has no session flag, but still needs to block commands directed at its parent.
@Observable
final class IOSDatabaseKeyboardAvailability {
    var blockingPresentations: Set<UUID> = []
}

extension EnvironmentValues {
    @Entry var databaseKeyboardAvailability: IOSDatabaseKeyboardAvailability?
}

extension View {
    func iosDatabaseKeyboardShortcuts(
        session: DatabaseSession?, fileActions: IOSDatabaseFileActions? = nil
    ) -> some View {
        modifier(IOSDatabaseKeyboardShortcuts(session: session, fileActions: fileActions))
    }
}

/// UIKit owns keyboard registration; SwiftUI supplies the current scene's actions and
/// availability. Existing field focus is preserved; no process-wide current session.
private struct IOSDatabaseKeyboardShortcuts: ViewModifier {
    let session: DatabaseSession?
    let fileActions: IOSDatabaseFileActions?
    @State private var availability = IOSDatabaseKeyboardAvailability()

    private var canUseFiles: Bool {
        availability.blockingPresentations.isEmpty && fileActions?.isEnabled == true
            && session?.isShowingFileExporter != true && session?.isChangingPassword != true
    }

    private var canUseSession: Bool {
        guard let session else { return false }
        return availability.blockingPresentations.isEmpty
            && !(fileActions?.blocksSessionCommands ?? false)
            && session.canBeginNewDatabase && session.alert == nil
            && !session.isShowingSaveAsExporter && !session.isShowingFileExporter
            && !session.isChangingPassword && session.pendingDeletion == nil
    }

    func body(content: Content) -> some View {
        content
            .background {
                DatabaseKeyboardRegistration(actions: actions)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .environment(\.databaseKeyboardAvailability, availability)
    }

    /// Enabled states are read while SwiftUI evaluates the body so observation updates
    /// registration. Each action also rechecks its guard when UIKit invokes it.
    private var actions: [DatabaseKeyboardAction] {
        [
            DatabaseKeyboardAction(
                title: "New Database…", input: "n", modifiers: [.command, .shift],
                isEnabled: canUseFiles
            ) {
                guard canUseFiles, let fileActions else { return }
                fileActions.newDatabase()
            },
            DatabaseKeyboardAction(
                title: "Open Database…", input: "o", modifiers: .command,
                isEnabled: canUseFiles
            ) {
                guard canUseFiles, let fileActions else { return }
                fileActions.openDatabase()
            },
            DatabaseKeyboardAction(
                title: "New Record", input: "n", modifiers: .command,
                isEnabled: canUseSession && session?.canBeginNewRecord == true
            ) {
                guard canUseSession, let session, session.canBeginNewRecord else { return }
                session.beginNewRecord()
            },
            DatabaseKeyboardAction(
                title: "Edit", input: "e", modifiers: .command,
                isEnabled: canUseSession && session?.canBeginEditing == true
            ) {
                guard canUseSession, let session, session.canBeginEditing else { return }
                session.beginEditing()
            },
            DatabaseKeyboardAction(
                title: "Done", input: "\r", modifiers: .command,
                isEnabled: canUseSession && session?.isEditing == true
            ) {
                guard canUseSession, let session, session.isEditing else { return }
                session.finishEditing()
            },
            DatabaseKeyboardAction(
                title: "Cancel Edit", input: UIKeyCommand.inputEscape, modifiers: [],
                isEnabled: canUseSession && session?.isEditing == true
            ) {
                guard canUseSession, let session, session.isEditing else { return }
                session.cancelEditing()
            },
            DatabaseKeyboardAction(
                title: "Find", input: "f", modifiers: .command,
                isEnabled: canUseSession && session?.isUnlocked == true && session?.isEditing == false,
                wantsPriorityOverSystemBehavior: true, requestsSearchFocus: true
            ) {
                guard canUseSession, let session, session.isUnlocked, !session.isEditing else { return }
                session.requestSearchFocus()
            }
        ]
    }
}

private struct DatabaseKeyboardAction {
    let title: String
    let input: String
    let modifiers: UIKeyModifierFlags
    let isEnabled: Bool
    var wantsPriorityOverSystemBehavior = false
    var requestsSearchFocus = false
    let perform: () -> Void
}

extension UIResponder {
    @objc fileprivate func spielPasswordsPerformDatabaseKeyCommand(_ sender: UIKeyCommand) {
        let window: UIWindow?
        if let view = self as? UIView {
            window = view.window
        } else if let controller = self as? UIViewController {
            window = controller.viewIfLoaded?.window
        } else {
            window = nil
        }
        guard let window, let token = sender.propertyList as? String else { return }
        _ = DatabaseKeyboardRegistration.WindowProbe.dispatch(token, in: window)
    }
}

private struct DatabaseKeyboardRegistration: UIViewRepresentable {
    let actions: [DatabaseKeyboardAction]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WindowProbe {
        let view = WindowProbe()
        view.isUserInteractionEnabled = false
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window?.rootViewController)
        }
        view.reconcileFocus = { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.claimKeyboardIfUnowned(in: view)
        }
        view.onCommand = { [weak coordinator = context.coordinator] token in
            coordinator?.dispatch(token) ?? false
        }
        context.coordinator.onRequestSearchFocus = { [weak coordinator = context.coordinator, weak view] token in
            view?.focusSearchAfterPresentation {
                coordinator?.canDispatch(token) == true
            }
        }
        return view
    }

    func updateUIView(_ view: WindowProbe, context: Context) {
        context.coordinator.update(actions)
        context.coordinator.attach(to: view.window?.rootViewController)
        view.scheduleReconciliation()
    }

    static func dismantleUIView(_ view: WindowProbe, coordinator: Coordinator) {
        view.onWindowChange = nil
        view.reconcileFocus = nil
        view.onCommand = nil
        coordinator.onRequestSearchFocus = nil
        if view.isFirstResponder { view.resignFirstResponder() }
        coordinator.attach(to: nil)
    }

    final class WindowProbe: UIView {
        var onWindowChange: ((UIWindow?) -> Void)?
        var reconcileFocus: (() -> Void)?
        var onCommand: ((String) -> Bool)?
        override var canBecomeFirstResponder: Bool { true }

        static func firstResponder(in view: UIView) -> UIView? {
            if view.isFirstResponder { return view }
            for child in view.subviews {
                if let found = firstResponder(in: child) { return found }
            }
            return nil
        }

        /// UIKeyCommand copies retain propertyList, but can lose a custom subclass.
        /// Resolve its token only inside the responder's own window, without global state.
        static func dispatch(_ token: String, in view: UIView) -> Bool {
            if let probe = view as? WindowProbe, probe.onCommand?(token) == true { return true }
            for child in view.subviews {
                if dispatch(token, in: child) { return true }
            }
            return false
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?(window)
            scheduleReconciliation()
        }

        func scheduleReconciliation() {
            // SwiftUI may mount this view before assigning the window's root controller.
            // Reconcile once after mounting, and ignore work for a detached/moved view.
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                self.onWindowChange?(window)
                self.reconcileFocus?()
            }
        }

        /// SwiftUI presents/reveals search first; UIKit then focuses its public text field.
        /// Restrict the lookup and deferred action to this same active window.
        func focusSearchAfterPresentation(ifAllowed: @escaping () -> Bool) {
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, window.isKeyWindow,
                    window.rootViewController?.presentedViewController == nil,
                    ifAllowed() else { return }
                @MainActor func searchField(in view: UIView) -> UISearchTextField? {
                    guard !view.isHidden, view.alpha > 0 else { return nil }
                    if let field = view as? UISearchTextField,
                        field.isEnabled, field.isUserInteractionEnabled,
                        window.bounds.intersects(field.convert(field.bounds, to: window))
                    {
                        return field
                    }
                    for child in view.subviews {
                        if let field = searchField(in: child) { return field }
                    }
                    return nil
                }
                searchField(in: window)?.becomeFirstResponder()
            }
        }
    }

    final class Coordinator {
        private weak var controller: UIViewController?
        private var actions: [DatabaseKeyboardAction] = []
        private var commands: [UIKeyCommand] = []
        private let tokenPrefix = UUID().uuidString + ":"
        private var registeredTokens: Set<String> = []
        var onRequestSearchFocus: ((String) -> Void)?

        func update(_ actions: [DatabaseKeyboardAction]) {
            self.actions = actions
            replaceCommands()
        }

        func canDispatch(_ token: String) -> Bool {
            guard registeredTokens.contains(token), token.hasPrefix(tokenPrefix),
                let index = Int(token.dropFirst(tokenPrefix.count)),
                actions.indices.contains(index), actions[index].isEnabled else { return false }
            return true
        }

        func dispatch(_ token: String) -> Bool {
            guard canDispatch(token), let index = Int(token.dropFirst(tokenPrefix.count)) else { return false }
            let requestsSearchFocus = actions[index].requestsSearchFocus
            actions[index].perform()
            if requestsSearchFocus { onRequestSearchFocus?(token) }
            return true
        }

        func attach(to controller: UIViewController?) {
            guard self.controller !== controller else { return }
            removeCommands()
            self.controller = controller
            replaceCommands()
        }

        /// Noneditable screens still need a keyboard responder. Claim only an otherwise
        /// unowned keyboard in this window; text/search fields and modal flows keep focus.
        func claimKeyboardIfUnowned(in view: WindowProbe) {
            guard let window = view.window, window.isKeyWindow, !commands.isEmpty,
                controller?.presentedViewController == nil,
                WindowProbe.firstResponder(in: window) == nil else { return }
            view.becomeFirstResponder()
        }

        private func removeCommands() {
            for command in commands {
                controller?.removeKeyCommand(command)
            }
            commands = []
            registeredTokens = []
        }

        private func replaceCommands() {
            removeCommands()
            guard let controller else { return }
            for (index, action) in actions.enumerated() where action.isEnabled {
                let token = tokenPrefix + String(index)
                let command = UIKeyCommand(
                    title: action.title, image: nil,
                    action: #selector(UIResponder.spielPasswordsPerformDatabaseKeyCommand(_:)),
                    input: action.input, modifierFlags: action.modifiers, propertyList: token)
                command.discoverabilityTitle = action.title
                // Find must activate this scene's record search rather than a system
                // search action elsewhere in the split view. Others retain system priority.
                command.wantsPriorityOverSystemBehavior = action.wantsPriorityOverSystemBehavior
                registeredTokens.insert(token)
                commands.append(command)
                controller.addKeyCommand(command)
            }
        }
    }
}
#endif
