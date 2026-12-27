import SwiftUI

#if os(macOS)
import AppKit
#endif

/// The About window: the app's icon, name and version, and the SpielSoft branding. It
/// replaces the standard About panel. There is no licence text here: the owner's own builds
/// are not bound by the Apache licence (see `LICENSE` and `TRADEMARKS.md`). A fork that distributes builds
/// removes the SpielSoft branding (see `TRADEMARKS.md`).
struct AboutView: View {
    static let windowID = "about"

    /// The repository, the target of the "Source code" link.
    static let sourceCodeURL = URL(string: "https://github.com/spielsoft/SpielPasswords")!
    static let privacyPolicyURL = URL(string: "https://spielsoft.com/spielpasswords/privacy.html")!

    /// "Version 1.0 (1)", from the bundle's short version and build number.
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }

    /// The app's icon. The Mac hands it over as the running application's image. iOS has no
    /// such call and cannot read an app icon set, so it shows the catalog's `AppIconImage`,
    /// the same 1024-pixel artwork, clipped to the corners the system gives an app icon.
    private var appIcon: some View {
        #if os(macOS)
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
        #else
        Image("AppIconImage")
            .resizable()
            .clipShape(.rect(cornerRadius: 96 * 0.2237, style: .continuous))
        #endif
    }

    var body: some View {
        VStack(spacing: 4) {
            Text("A SpielSoft product")
                .font(.callout)
                .foregroundStyle(.secondaryText)
                .padding(.bottom, 12)
            appIcon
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

            Text("© 2026 Ian Spielman (SpielSoft)")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
                .padding(.top, 16)
            Link("Source code", destination: Self.sourceCodeURL)
                .font(.footnote)
            Link("Privacy policy", destination: Self.privacyPolicyURL)
                .font(.footnote)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 28)
        #if os(macOS)
        .frame(width: 320)
        .fixedSize()
        #else
        .frame(maxWidth: 320)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }
}

#if os(iOS)
/// About as a sheet: the same view with a Done button, as Settings-style screens close.
struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.databaseKeyboardAvailability) private var keyboardAvailability
    @State private var keyboardBlockID = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                AboutView()
                    .frame(maxWidth: .infinity)
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { keyboardAvailability?.blockingPresentations.insert(keyboardBlockID) }
        .onDisappear { keyboardAvailability?.blockingPresentations.remove(keyboardBlockID) }
    }
}
#endif
