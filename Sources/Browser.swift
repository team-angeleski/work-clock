import AppKit

/// Reads the site in a browser's active tab, so a "tab" can be picked instead of the whole browser.
/// Picked items are keys: "com.apple.Notes" for an app, "com.google.Chrome|github.com" for a site.
enum Browser {
    /// Apple event codes for "the URL of the front window's selected tab", per browser.
    private static let chromium: (tab: String, url: String) = ("acTa", "URL ")
    private static let sources: [String: (tab: String, url: String)] = [
        "com.google.Chrome": chromium,
        "com.brave.Browser": chromium,
        "com.microsoft.edgemac": chromium,
        "company.thebrowser.Browser": chromium,
        "com.apple.Safari": ("cTab", "pURL"),
    ]

    /// Sites that never count unless you picked them yourself.
    static let distractions = ["youtube.com", "tiktok.com", "instagram.com", "facebook.com", "x.com",
                               "twitter.com", "reddit.com", "netflix.com", "twitch.tv"]

    static func isBrowser(_ bundle: String) -> Bool { sources[bundle] != nil }

    /// The copy of a browser the person is actually using. Tools sometimes run a second, hidden
    /// copy with the same bundle id; asking by bundle id can reach that one instead, so every
    /// request goes to this process by pid.
    static func process(_ bundle: String) -> pid_t? {
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundle {
            return front.processIdentifier
        }
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
        return (all.first { $0.activationPolicy == .regular } ?? all.first)?.processIdentifier
    }

    private static func code(_ s: String) -> FourCharCode { s.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }

    private static func specifier(want: String, form: String, _ selector: NSAppleEventDescriptor,
                                  from container: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        let r = NSAppleEventDescriptor.record()
        r.setDescriptor(.init(typeCode: code(want)), forKeyword: code("want"))
        r.setDescriptor(.init(enumCode: code(form)), forKeyword: code("form"))
        r.setDescriptor(selector, forKeyword: code("seld"))
        r.setDescriptor(container, forKeyword: code("from"))
        return r.coerce(toDescriptorType: code("obj "))
    }

    /// "selected tab of window 1" for this browser.
    private static func frontTab(_ bundle: String) -> NSAppleEventDescriptor? {
        guard let codes = sources[bundle],
              let window = specifier(want: "cwin", form: "indx", .init(int32: 1), from: .null()) else { return nil }
        return specifier(want: "prop", form: "prop", .init(typeCode: code(codes.tab)), from: window)
    }

    private static func send(_ event: String, _ object: NSAppleEventDescriptor, to pid: pid_t) -> NSAppleEventDescriptor? {
        let e = NSAppleEventDescriptor(eventClass: code("core"), eventID: code(event),
                                       targetDescriptor: .init(processIdentifier: pid),
                                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        e.setParam(object, forKeyword: code("----"))
        return try? e.sendEvent(options: [.waitForReply], timeout: 2)
    }

    /// "github.com" for the front tab, or nil if unreadable (no window, or permission denied).
    static func domain(of bundle: String) -> String? {
        guard let codes = sources[bundle], let pid = process(bundle), let tab = frontTab(bundle),
              let url = specifier(want: "prop", form: "prop", .init(typeCode: code(codes.url)), from: tab),
              let text = send("getd", url, to: pid)?.paramDescriptor(forKeyword: code("----"))?.stringValue
        else { return nil }
        // New tab, settings and other non-web pages read as "" so they are never picked.
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme ?? ""),
              let host = url.host(), !host.isEmpty else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Closes the front tab of that exact process. False if the browser refused or didn't answer.
    static func closeFrontTab(_ bundle: String, pid: pid_t) -> Bool {
        guard let tab = frontTab(bundle), let reply = send("clos", tab, to: pid) else { return false }
        return reply.paramDescriptor(forKeyword: code("errn")) == nil
    }

    /// Closed on sight until 2 hours of focus today, and always while the clock is running.
    static let morningBlock = ["instagram.com", "youtube.com"]
    static let blockUntilFocus: TimeInterval = 2 * 3600

    static func isBlocked(_ domain: String) -> Bool {
        morningBlock.contains { domain == $0 || domain.hasSuffix("." + $0) }
    }

    static func isDistraction(_ domain: String) -> Bool {
        distractions.contains { domain == $0 || domain.hasSuffix("." + $0) }
    }

    /// Splits a key into its app and optional site.
    static func split(_ key: String) -> (bundle: String, domain: String?) {
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        return (parts[0], parts.count > 1 ? parts[1] : nil)
    }
}
