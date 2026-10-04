import Foundation

extension Record {
    /// The host shown under the account name in the list: the website URL's host without
    /// a leading `www.`, lowercased. Text with no scheme is read as if it began with
    /// `https://`. When there is no host, the trimmed text is returned as typed.
    public var displayHost: String {
        let trimmed = websiteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = Self.parsedWebsiteURL(trimmed)?.host(percentEncoded: false),
              !host.isEmpty
        else { return trimmed }
        let lowered = host.lowercased()
        return lowered.hasPrefix("www.") && lowered.count > 4
            ? String(lowered.dropFirst(4)) : lowered
    }

    /// The URL the link in the detail view opens, or nil. Only `http` and `https` URLs
    /// with a host open (DESIGN.md → Interface). Text with no scheme gets `https://` in front;
    /// anything with another scheme (`javascript:`, `file:`, `mailto:`, ...) is nil.
    public var openableURL: URL? {
        let trimmed = websiteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.parsedWebsiteURL(trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host(percentEncoded: false), !host.isEmpty
        else { return nil }
        return url
    }

    /// Parses trimmed website text. Text that starts with a scheme is parsed as written;
    /// text without one is parsed with `https://` in front.
    ///
    /// A scheme is `letters, digits, + . -` up to a colon, which is also what the start of
    /// `localhost:8080` or `example.com:8443/x` looks like. When what follows the colon is
    /// a port number, the text is a host and port, not a scheme. Without this check,
    /// `javascript:alert(1)` would become `https://javascript:alert(1)`; with it, that text
    /// keeps its `javascript` scheme and is refused by `openableURL`.
    private static func parsedWebsiteURL(_ trimmed: String) -> URL? {
        guard !trimmed.isEmpty else { return nil }
        if hasExplicitScheme(trimmed) { return URL(string: trimmed) }
        return URL(string: "https://" + trimmed)
    }

    private static func hasExplicitScheme(_ text: String) -> Bool {
        guard let colon = text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression)
        else { return false }
        let rest = text[colon.upperBound...]
        return rest.range(of: "^[0-9]+([/?#]|$)", options: .regularExpression) == nil
    }
}
