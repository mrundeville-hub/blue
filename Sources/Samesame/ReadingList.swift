import AppKit

// "Send to iPhone" without an account of Blue's: the link goes into Safari's Reading List, and iCloud carries that to the user's other
// devices. It stands in Safari on this Mac too, which the words say.
@MainActor
enum ReadingList {
    /// What would be sent.
    static func link(_ tab: Tab) -> URL? {
        guard !tab.isInternal, let url = tab.url, ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return CleanLinks.shared(url)
    }

    /// Tests look here: they add nothing to anybody's list.
    static var add: (URL, Browser) -> Bool = { url, browser in
        guard let service = NSSharingService(named: .addToSafariReadingList), service.canPerform(withItems: [url]) else { return false }
        failure.browser = browser
        service.delegate = failure
        service.perform(withItems: [url])
        return true
    }

    private static let failure = Failure()
    private final class Failure: NSObject, NSSharingServiceDelegate {
        weak var browser: Browser?
        func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: any Error) { browser?.show(L("Safari didn't take the link")) }
    }
}

extension Browser {
    func sendToPhone(_ tab: Tab) {
        guard let url = ReadingList.link(tab) else { return }
        show(ReadingList.add(url, self) ? L("In Safari's Reading List. iCloud takes it to your iPhone") : L("Safari didn't take the link"))
    }
}
