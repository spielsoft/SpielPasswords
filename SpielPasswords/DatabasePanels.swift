#if os(macOS)
import AppKit
import Foundation
import UniformTypeIdentifiers

/// The Open and Save panels for database files.
enum DatabasePanels {
    /// Declared in `Config/Info.plist`, so macOS knows the `.spielpasswords` extension
    /// and the panels can filter by it. The identifier stays fixed when the bundle ID moves.
    private static let fileType: UTType = {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "SPDatabaseTypeIdentifier") as? String,
              !identifier.isEmpty else {
            preconditionFailure("Info.plist is missing SPDatabaseTypeIdentifier; check Config/Shared.xcconfig is applied to the target.")
        }
        return UTType(exportedAs: identifier)
    }()

    /// Asks which database to open. Nil if the user cancels.
    static func chooseDatabaseToOpen() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Open Database"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // Database files only by default, matched by extension in the filter's delegate
        // method rather than by registered type, so another build of the app that claimed
        // the type does not grey out the file. The pop-up can switch to All Files, so that
        // a file that is not a database gets a clear error (the header check) instead of
        // being unreachable.
        let filter = OpenPanelFilter(panel: panel)
        panel.delegate = filter
        panel.accessoryView = filter.view
        panel.isAccessoryViewDisclosed = true
        defer { withExtendedLifetime(filter) {} }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    /// Asks where to save a new database. Nil if the user cancels.
    static func chooseNewDatabaseLocation() -> URL? {
        let panel = NSSavePanel()
        panel.title = "New Database"
        // The panel adds the extension for the allowed type.
        panel.nameFieldStringValue = "SpielPasswords"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [fileType]
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}

/// The panel delegate and the "Show:" pop-up in the open panel's accessory area. The
/// pop-up switches the panel between database files and every file. Both the pop-up's
/// target and the panel's delegate are weak references, so the caller keeps this object
/// alive while the panel runs.
@MainActor
private final class OpenPanelFilter: NSObject, NSOpenSavePanelDelegate {
    let view: NSView
    private weak var panel: NSOpenPanel?
    private let popUp = NSPopUpButton(frame: .zero, pullsDown: false)

    private var databasesOnly: Bool { popUp.indexOfSelectedItem == 0 }

    init(panel: NSOpenPanel) {
        self.panel = panel
        popUp.addItems(withTitles: ["SpielPasswords Databases", "All Files"])
        let label = NSTextField(labelWithString: "Show:")
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let stack = NSStackView(views: [label, popUp])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        view = stack
        super.init()
        popUp.target = self
        popUp.action = #selector(filterChanged)
    }

    @objc private func filterChanged() {
        panel?.validateVisibleColumns()
    }

    /// Plain folders are always enabled so the user can navigate. In database mode a file
    /// (a package counts as a file, since a database is a flat file) is enabled when its
    /// extension is `spielpasswords`, whatever type macOS has registered for it.
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        guard databasesOnly else { return true }
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        if values?.isPackage == true { return false }
        if values?.isDirectory == true { return true }
        return url.pathExtension.lowercased() == "spielpasswords"
    }
}

#endif
