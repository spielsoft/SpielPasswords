import Foundation
import Testing
import SpielPasswordsCore

private func record(url: String) -> Record {
    let when = Date(timeIntervalSinceReferenceDate: 1_000)
    return Record(id: UUID(), accountName: "Example", websiteURL: url, logins: [],
                  notes: "", created: when, modified: when)
}

@Suite struct DisplayHostTests {
    @Test func hostWithoutWWW() {
        #expect(record(url: "https://www.brave.com/x").displayHost == "brave.com")
    }

    @Test func schemeLessText() {
        #expect(record(url: "brave.com").displayHost == "brave.com")
        #expect(record(url: "www.brave.com/path").displayHost == "brave.com")
    }

    @Test func surroundingWhitespaceIsTrimmed() {
        #expect(record(url: "  brave.com  ").displayHost == "brave.com")
    }

    @Test func hostIsLowercased() {
        #expect(record(url: "HTTPS://WWW.Brave.COM/X").displayHost == "brave.com")
    }

    @Test func onlyALeadingWWWIsDropped() {
        #expect(record(url: "https://api.www.brave.com").displayHost == "api.www.brave.com")
        #expect(record(url: "https://wwwbrave.com").displayHost == "wwwbrave.com")
    }

    @Test func subdomainsAndPortsKeepTheHostOnly() {
        #expect(record(url: "https://api-dashboard.search.brave.com/a?b=c").displayHost
            == "api-dashboard.search.brave.com")
        #expect(record(url: "localhost:8080").displayHost == "localhost")
        #expect(record(url: "http://192.0.2.1:3000/admin").displayHost == "192.0.2.1")
    }

    @Test func textThatDoesNotParseIsShownAsTyped() {
        #expect(record(url: "not a url").displayHost == "not a url")
        #expect(record(url: "  not a url ").displayHost == "not a url")
    }

    @Test func emptyAndWhitespaceGiveAnEmptyHost() {
        #expect(record(url: "").displayHost == "")
        #expect(record(url: "   ").displayHost == "")
    }

    @Test func nonWebSchemesFallBackToTheTrimmedText() {
        #expect(record(url: "mailto:a@example.com").displayHost == "mailto:a@example.com")
        #expect(record(url: "javascript:alert(1)").displayHost == "javascript:alert(1)")
    }
}

@Suite struct OpenableURLTests {
    @Test func httpsURLOpens() {
        #expect(record(url: "https://www.brave.com/x").openableURL
            == URL(string: "https://www.brave.com/x"))
    }

    @Test func schemeLessTextGetsHTTPS() {
        #expect(record(url: "brave.com").openableURL == URL(string: "https://brave.com"))
        #expect(record(url: "brave.com/a/b?c=d").openableURL
            == URL(string: "https://brave.com/a/b?c=d"))
    }

    @Test func plainHTTPOpens() {
        #expect(record(url: "http://example.com").openableURL == URL(string: "http://example.com"))
    }

    @Test func schemeIsCaseInsensitive() {
        let url = record(url: "HTTP://Example.com").openableURL
        #expect(url != nil)
        #expect(url?.host()?.lowercased() == "example.com")
        #expect(record(url: "HTTPS://Example.com").openableURL != nil)
    }

    @Test func surroundingWhitespaceIsTrimmed() {
        #expect(record(url: "  brave.com  ").openableURL == URL(string: "https://brave.com"))
    }

    @Test func hostWithPortAndNoSchemeOpens() {
        // "localhost:8080" looks like "scheme:rest" but the rest is a port.
        #expect(record(url: "localhost:8080").openableURL == URL(string: "https://localhost:8080"))
        #expect(record(url: "example.com:8443/admin").openableURL
            == URL(string: "https://example.com:8443/admin"))
    }

    @Test func textThatDoesNotParseIsNil() {
        #expect(record(url: "not a url").openableURL == nil)
        #expect(record(url: "").openableURL == nil)
        #expect(record(url: "   ").openableURL == nil)
    }

    @Test func javascriptIsNil() {
        #expect(record(url: "javascript:alert(1)").openableURL == nil)
        #expect(record(url: "JavaScript:alert(1)").openableURL == nil)
        #expect(record(url: "javascript://example.com/%0Aalert(1)").openableURL == nil)
    }

    @Test func fileIsNil() {
        #expect(record(url: "file:///etc/passwd").openableURL == nil)
        #expect(record(url: "file://localhost/etc/passwd").openableURL == nil)
    }

    @Test func mailtoAndOtherSchemesAreNil() {
        #expect(record(url: "mailto:a@example.com").openableURL == nil)
        #expect(record(url: "ftp://example.com/x").openableURL == nil)
        #expect(record(url: "ssh://example.com").openableURL == nil)
        #expect(record(url: "tel:+15555550100").openableURL == nil)
        #expect(record(url: "data:text/html,hello").openableURL == nil)
    }

    @Test func httpsWithoutAHostIsNil() {
        #expect(record(url: "https://").openableURL == nil)
        #expect(record(url: "https:///path").openableURL == nil)
        #expect(record(url: "http://:80").openableURL == nil)
    }
}
