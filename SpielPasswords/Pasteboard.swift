#if os(macOS)
import AppKit

/// The one way the app puts text on the clipboard (`DESIGN.md` → Detail, view mode).
/// Credentials are concealed: the empty item of type `org.nspasteboard.ConcealedType` tells
/// clipboard-history tools to skip them. Something that is not a secret, such as a website
/// URL, passes `concealed: false`. There is no auto-clear.
enum Pasteboard {
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func copy(_ value: String, concealed: Bool = true) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        if concealed { pasteboard.setData(Data(), forType: concealedType) }
    }
}
#endif
