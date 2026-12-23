import SwiftUI
import WebKit

/// A page that didn't load, in words.
struct LoadError: Equatable {
    let title: String, detail: String
    let url: URL?
    /// No connection: worth trying again when it's back.
    let offline: Bool
    /// There is no such address, or not any more.
    var nowhere = false
    /// Fingerprint of the certificate that isn't trusted, when that is all that's wrong: the user may trust it.
    var certificate: String?

    /// A page an agent's script ran on wanted to go somewhere (`Tab.goOffline`).
    init(cutOff page: URL?) {
        (url, offline) = (page, false)
        (title, detail) = (L("This page is cut off from the internet"), L("An agent's script ran on it, so nothing can be sent from here. Load the page again to go on."))
    }

    /// Its process died again and again.
    init(crashing page: URL?) {
        (url, offline) = (page, false)
        (title, detail) = (L("This page keeps crashing"), L("Blue stopped loading it again by itself."))
    }

    /// nil for what isn't a failure: a stopped load, a new one taking over, a link that became a download.
    init?(_ error: any Error, tried: URL?) {
        let e = error as NSError
        if e.domain == "WebKitErrorDomain", e.code == 102 || e.code == 204 { return nil }
        if e.domain == NSURLErrorDomain, e.code == NSURLErrorCancelled { return nil }
        let url = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? tried, host = url?.host() ?? L("this site")
        self.url = url
        let code = e.domain == NSURLErrorDomain ? e.code : 0
        if [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid].contains(code),
           let trust = e.userInfo[NSURLErrorFailingURLPeerTrustErrorKey] { certificate = Certificates.fingerprint(trust as! SecTrust) }
        offline = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff].contains(code)
        nowhere = [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed].contains(code)
        (title, detail) = switch code {
        case _ where e.domain == "WebKitErrorDomain" && e.code == 104: (L("Blue didn't open \(host)"), L("It's on a list of scams, malware or ads. If you trust it, turn off “Block ads and trackers” for this site in Site Controls."))
        case _ where offline: (L("No internet connection"), L("This page opens by itself when you're back online."))
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: (L("Can't find \(host)"), L("Check the address for typos, or your connection."))
        case NSURLErrorTimedOut: (L("\(host) isn't answering"), L("It may be busy or down. Try again in a moment."))
        case NSURLErrorCannotConnectToHost: (L("Can't connect to \(host)"), L("The server refused the connection or is down."))
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected:
            (L("The connection to \(host) isn't private"), L("Its certificate can't be trusted, so someone could read what you send. Blue didn't open it."))
        case NSURLErrorHTTPTooManyRedirects: (L("\(host) keeps redirecting"), L("Clearing this site's cookies (⌘E → …) may help."))
        case NSURLErrorAppTransportSecurityRequiresSecureConnection: (L("\(host) has no secure version"), L("This address works only over HTTPS here."))
        default: (L("Can't open this page"), e.localizedDescription)
        }
    }
}

struct LoadErrorView: View {
    let error: LoadError
    let retry: () -> Void
    var trust: () -> Void = {}
    /// The day of Blue's copy, when it has one (GonePage.swift).
    var copy: String?
    var showCopy: () -> Void = {}

    var body: some View {
        VStack(spacing: 10) {
            Icon(error.offline ? "wifi-slash" : "warning-fill", size: 40).foregroundStyle(.secondary).padding(.bottom, 6)
            Text(error.title).font(.system(size: 20, weight: .semibold)).multilineTextAlignment(.center)
            Text(error.detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Try Again", action: retry).controlSize(.large).padding(.top, 10)
            if error.certificate != nil { Button("Open anyway…", action: trust).buttonStyle(.plain).foregroundStyle(.secondary) }
            if let copy { Button("See what it said on \(copy)", action: showCopy).buttonStyle(.link).padding(.top, 4) }
        }
        .frame(maxWidth: 420).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
