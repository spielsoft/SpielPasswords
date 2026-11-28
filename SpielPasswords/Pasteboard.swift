import Foundation
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The one way the app puts text on the clipboard (`DESIGN.md` → Detail, view mode).
/// Credentials are concealed: the empty item of type `org.nspasteboard.ConcealedType` tells
/// clipboard-history tools to skip them. Something that is not a secret, such as a website
/// URL, passes `concealed: false`. There is no auto-clear.
///
/// On iOS every copy is local-only, so it is not offered to the user's other devices through
/// Universal Clipboard (`DESIGN.md` → Interface → iOS). iOS has no concealed marker beyond
/// that, so `concealed` changes nothing there.
enum Pasteboard {
    #if os(macOS)
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    #endif

    static func copy(_ value: String, concealed: Bool = true) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        if concealed { pasteboard.setData(Data(), forType: concealedType) }
        #else
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: value]], options: [.localOnly: true])
        #endif
    }
}
