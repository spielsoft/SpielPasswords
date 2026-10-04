#if os(macOS)
import AppKit
import SwiftUI

/// The About window: the app's icon, name and version, and the SpielSoft branding. It
/// replaces the standard About panel. There is no licence text here: the owner's own builds
/// are not bound by the Apache licence (`SLICES.md` → R1). A fork that distributes builds
/// removes the SpielSoft branding (see `TRADEMARKS.md`).
struct AboutView: View {
    static let windowID = "about"

    /// The repository, the target of the "Source code" link.
    static let sourceCodeURL = URL(string: "https://github.com/spielsoft/SpielPasswords")!

    /// "Version 1.0 (1)", from the bundle's short version and build number.
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("SpielPasswords")
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 4)
            Text(versionText)
                .font(.callout)
                .foregroundStyle(.secondaryText)
                .textSelection(.enabled)

            VStack(spacing: 6) {
                Text("A SpielSoft product")
                    .font(.callout)
                    .foregroundStyle(.secondaryText)
                Image("SpielSoftLogo")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 180)
                    .foregroundStyle(.primary)
                    .accessibilityLabel("SpielSoft")
            }
            .padding(.top, 16)

            Text("© 2026 SpielSoft")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
                .padding(.top, 16)
            Link("Source code", destination: Self.sourceCodeURL)
                .font(.footnote)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 28)
        .frame(width: 320)
        .fixedSize()
    }
}
#endif
