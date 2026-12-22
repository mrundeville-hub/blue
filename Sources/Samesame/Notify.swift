import SwiftUI
import UserNotifications
import WebKit

/// Site notifications (Slack, Gmail, Telegram Web…): WKWebView has the Notification API but nothing
/// shows them, so the page's `Notification` is replaced with a bridge to macOS notifications.
/// Each site asks once (remembered in Settings → Privacy); clicking a notification opens its tab.
/// ponytail: only while the tab is open — WKWebView has no Push API / background service workers.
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

    /// Page-world script: the replacement `Notification` class, seeded with this site's current answer.
    static var script: WKUserScript {
        let answers = Dictionary(uniqueKeysWithValues: SitePermissions.all.compactMap { key, allowed in
            key.hasSuffix("|\(kind)") ? (String(key.dropLast(kind.count + 1)), allowed ? "granted" : "denied") : nil
        })
        let map = String(decoding: try! JSONEncoder().encode(answers), as: UTF8.self)
        return WKUserScript(source: """
        (() => {
          let permission = (\(map))[location.host] || 'default';
          const live = new Map();
          class Notification extends EventTarget {
            constructor(title, options = {}) {
              super();
              Object.assign(this, { title: String(title), body: String(options.body || ''), tag: String(options.tag || ''),
                                    icon: String(options.icon || ''), data: options.data, onclick: null, onclose: null, onshow: null, onerror: null });
              if (permission !== 'granted') { setTimeout(() => this.onerror && this.onerror(new Event('error'))); return; }
              this._id = Math.random().toString(36).slice(2);
              live.set(this._id, this);
              window.webkit.messageHandlers.ssNotify.postMessage({ type: 'show', id: this._id, title: this.title, body: this.body, tag: this.tag });
              setTimeout(() => { const e = new Event('show'); this.dispatchEvent(e); this.onshow && this.onshow(e); });
            }
            close() {
              if (!this._id) return;
              live.delete(this._id);
              window.webkit.messageHandlers.ssNotify.postMessage({ type: 'close', id: this._id });
              const e = new Event('close'); this.dispatchEvent(e); this.onclose && this.onclose(e);
            }
            static get permission() { return permission; }
            static requestPermission(callback) {
              return window.webkit.messageHandlers.ssNotifyPermission.postMessage(location.host).then(answer => {
                permission = answer; if (callback) callback(answer); return answer;
              });
            }
          }
          Object.defineProperty(window, 'Notification', { value: Notification, writable: true, configurable: true });
          window.__ssNotificationClicked = id => {
            const n = live.get(id); if (!n) return;
            const e = new Event('click'); n.dispatchEvent(e); n.onclick && n.onclick(e);
          };
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }

    static func register(on controller: WKUserContentController) {
        controller.add(NotifyHandler(), contentWorld: .page, name: "ssNotify")
        controller.addScriptMessageHandler(NotifyPermissionHandler(), contentWorld: .page, name: "ssNotifyPermission")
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

    static func show(id: String, title: String, body: String, tag: String, from webView: WKWebView) {
        guard let host = webView.url?.host(), permission(host) == "granted",
              let tab = Agent.browser?.tabs.first(where: { $0.owns(webView) }) else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.subtitle = host
        content.sound = .default
        content.threadIdentifier = host
        content.userInfo = ["tab": tab.id.uuidString, "id": id]
        // A tag replaces the site's earlier notification with the same tag, as on the web.
        let identifier = tag.isEmpty ? id : "\(host)|\(tag)"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}

final class NotifyHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let id = m["id"] as? String, let webView = message.webView else { return }
        if m["type"] as? String == "close" {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
            return
        }
        Notify.show(id: id, title: m["title"] as? String ?? "", body: m["body"] as? String ?? "", tag: m["tag"] as? String ?? "", from: webView)
    }
}

final class NotifyPermissionHandler: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let host = message.webView?.url?.host() else { return ("denied", nil) }
        let current = Notify.permission(host)
        return (current == "default" ? await Notify.ask(host, in: message.webView?.window) : current, nil)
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
        guard let tabID = info["tab"] as? String, let id = info["id"] as? String else { return }
        await MainActor.run {
            guard let browser = Agent.browser, let tab = browser.tabs.first(where: { $0.id.uuidString == tabID }) else { return }
            browser.selectedID = tab.id
            NSApp.activate()
            tab.webView.evaluateJavaScript("window.__ssNotificationClicked && window.__ssNotificationClicked(\(String(decoding: try! JSONEncoder().encode(id), as: UTF8.self)))")
        }
    }
}
