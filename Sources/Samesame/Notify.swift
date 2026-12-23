import SwiftUI
import UserNotifications
import WebKit

/// Site notifications (Slack, Gmail, Telegram Web…): WKWebView has the Notification API but nothing
/// shows them, so the page's `Notification` is replaced with a bridge to macOS notifications.
/// Each site asks once (remembered in Settings → Privacy); clicking a notification opens its tab. What a page shows
/// through its service worker's registration comes the same way.
/// ponytail: only while the tab is open — WKWebView has no Push API, and a worker's own script isn't reached, so what it
/// shows by itself, and its `notificationclick`, don't work.
@MainActor
enum Notify {
    static let kind = "notifications"

    static func permission(_ host: String) -> String {
        switch SitePermissions.all["\(host)|\(kind)"] {
        case true?: "granted"
        case false?: "denied"
        case nil: "default"
        }
    }

    /// Page-world scripts: the replacement `Notification` class, knowing this site's answer from the start. A page can look into
    /// what runs in it, so the answers of other sites never come along: they only decide which of the three it gets.
    static var scripts: [WKUserScript] {
        let hosts = Dictionary(grouping: SitePermissions.all.keys.filter { $0.hasSuffix("|\(kind)") }.map { String($0.dropLast(kind.count + 1)) }, by: permission)
        let answered = hosts.compactMap { answer, hosts in WKUserScript.only(script(answer), at: .atDocumentStart, on: hosts) }
        // Without the SPI everyone gets this one, and hears the answer when it asks.
        return answered + [WKUserScript.only(script("default"), at: .atDocumentStart, except: hosts.values.flatMap(\.self))
            ?? WKUserScript(source: script("default"), injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)]
    }

    private static func script(_ answer: String) -> String { """
        (() => {
          const handler = window.webkit && window.webkit.messageHandlers.ssNotify; if (!handler) return;
          const send = handler.postMessage.bind(handler);
          let permission = '\(answer)';
          const tell = (on, type) => { const e = new Event(type); on.dispatchEvent(e); on['on' + type] && on['on' + type](e); };
          const shown = new Set(); // through a service worker's registration
          class Notification extends EventTarget {
            constructor(title, options = {}) {
              super();
              Object.assign(this, { title: String(title), body: String(options.body || ''), tag: String(options.tag || ''),
                                    icon: String(options.icon || ''), data: options.data, onclick: null, onclose: null, onshow: null, onerror: null });
              if (permission !== 'granted') { setTimeout(() => tell(this, 'error')); return; }
              this._id = Math.random().toString(36).slice(2);
              // The answer comes when it is clicked.
              send({ type: 'show', id: this._id, title: this.title, body: this.body, tag: this.tag }).then(() => { shown.delete(this); tell(this, 'click'); }, () => {});
              setTimeout(() => tell(this, 'show'));
            }
            close() {
              if (!this._id) return;
              shown.delete(this);
              send({ type: 'close', id: this._id, tag: this.tag }).catch(() => {});
              tell(this, 'close');
            }
            static get permission() { return permission; }
            static requestPermission(callback) {
              return send({ type: 'ask' }).then(answer => { permission = answer; if (callback) callback(answer); return answer; });
            }
          }
          Object.defineProperty(window, 'Notification', { value: Notification, writable: true, configurable: true });
          if (window.ServiceWorkerRegistration) Object.assign(ServiceWorkerRegistration.prototype, {
            async showNotification(title, options) {
              if (permission !== 'granted') throw new TypeError('No notification permission has been granted for this origin.');
              const n = new Notification(title, options);
              if (n.tag) for (const old of shown) if (old.tag === n.tag) shown.delete(old);
              shown.add(n);
            },
            async getNotifications(filter) { return [...shown].filter(n => !filter?.tag || n.tag === filter.tag); },
          });
        })();
        """ }

    static func register(on controller: WKUserContentController) {
        controller.addScriptMessageHandler(NotifyHandler(), contentWorld: .page, name: "ssNotify")
        // UNUserNotificationCenter throws outside an app bundle (swift test, the CLI).
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = NotifyDelegate.shared }
    }

    static func ask(_ host: String, in window: NSWindow?) async -> String {
        let alert = NSAlert()
        alert.messageText = L("\(host) wants to show notifications")
        alert.informativeText = L("They appear as macOS notifications while the site is open. Change it later in Settings → Privacy.")
        alert.addButton(withTitle: L("Allow"))
        alert.addButton(withTitle: L("Don't Allow"))
        let allowed = await alert.ask(in: window) == .alertFirstButtonReturn
        SitePermissions.set("\(host)|\(kind)", allowed)
        Web.reinstall() // new pages start with the updated answer
        if allowed { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        return allowed ? "granted" : "denied"
    }

    /// Notifications on screen → what tells the page they were clicked. The oldest go first.
    private static var clicks: [(id: String, tell: (Any?, String?) -> Void)] = []

    static func clicked(_ id: String) { clicks.first { $0.id == id }?.tell(true, nil); forget(id) }
    static func forget(_ id: String) { clicks.removeAll { $0.id == id } }

    /// `host` is whose it is: the page's, or its frame's own.
    static func show(id: String, title: String, body: String, tag: String, host: String, from webView: WKWebView, clicked: @escaping (Any?, String?) -> Void) {
        guard permission(host) == "granted", let tab = Agent.browser?.tabs.first(where: { $0.owns(webView) }) else { return clicked(nil, "not allowed") }
        clicks = clicks.suffix(99) + [(id, clicked)]
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.subtitle = host
        content.sound = .default
        content.threadIdentifier = host
        content.userInfo = ["tab": tab.id.uuidString, "id": id]
        deliver(UNNotificationRequest(identifier: name(id, tag, host), content: content, trigger: nil))
        MailCode.heard(title, body, from: host, in: tab)
    }

    /// A tag replaces the site's earlier notification with the same tag, as on the web.
    static func name(_ id: String, _ tag: String, _ host: String) -> String { tag.isEmpty ? id : "\(host)|\(tag)" }

    /// Tests look here instead of at the screen.
    static var deliver: (UNNotificationRequest) -> Void = { UNUserNotificationCenter.current().add($0) }
    static var withdraw: (String) -> Void = { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [$0]) }
}

/// Whose word it is comes from the frame WebKit names, never from the page: a frame speaks for its own site, and only the page's own site may ask.
final class NotifyHandler: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        let host = message.frameInfo.securityOrigin.host
        guard let m = message.body as? [String: Any], let webView = message.webView else { return replyHandler(nil, "?") }
        if m["type"] as? String == "ask" {
            let now = Notify.permission(host)
            guard now == "default" else { return replyHandler(now, nil) }
            guard message.frameInfo.isMainFrame || host == webView.url?.host(), !host.isEmpty, !Stage.holds(webView) else { return replyHandler("denied", nil) }
            Task { replyHandler(await Notify.ask(host, in: webView.window), nil) }
            return
        }
        guard let id = m["id"] as? String else { return replyHandler(nil, "?") }
        let tag = m["tag"] as? String ?? ""
        if m["type"] as? String == "close" {
            Notify.withdraw(Notify.name(id, tag, host))
            Notify.forget(id)
            return replyHandler(nil, nil)
        }
        Notify.show(id: id, title: m["title"] as? String ?? "", body: m["body"] as? String ?? "", tag: tag, host: host, from: webView, clicked: replyHandler)
    }
}

/// Click → the tab comes forward and the page gets its `click` event. Banners also show while
/// Blue is frontmost, unless that site's tab is the one on screen.
final class NotifyDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotifyDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        if notification.request.content.userInfo["handoff"] != nil { return [.banner, .sound] }
        let tabID = notification.request.content.userInfo["tab"] as? String
        let onScreen = await MainActor.run { NSApp.isActive && Agent.browser.map { b in b.tabs.contains { $0.id.uuidString == tabID && b.isShown($0) } } == true }
        return onScreen ? [] : [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if let id = info["handoff"] as? String {
            return await MainActor.run { if let b = Agent.browser, let h = b.handoffs.first(where: { $0.id.uuidString == id }) { b.take(h) } }
        }
        if let id = (info["watch"] as? String).flatMap(UUID.init) { return await MainActor.run { if let b = Agent.browser { Watching.open(id, b.store.front); b.store.front.raise() } } }
        guard let tabID = info["tab"] as? String, let id = info["id"] as? String else { return }
        await MainActor.run {
            guard let browser = Agent.browser, let tab = browser.tabs.first(where: { $0.id.uuidString == tabID }) else { return }
            browser.selectedID = tab.id
            NSApp.activate()
            Notify.clicked(id)
        }
    }
}
