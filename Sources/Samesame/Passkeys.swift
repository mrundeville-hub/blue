import Security
import WebKit

/// Passkeys need an entitlement Apple grants to browsers one by one. Without it WebKit still tells sites
/// they work (getClientCapabilities says yes to everything), so Google picks "use your passkey" and the sign-in
/// can't be finished. Until a build carries the entitlement, pages see a browser without passkeys and offer
/// the phone prompt, a code or the password instead.
enum Passkeys {
    static let allowed: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.web-browser.public-key-credential" as CFString, nil) as? Bool == true
    }()

    /// In the page's own world and every frame (sign-in forms are often framed), before the page's scripts.
    @MainActor static let hide = WKUserScript(source: """
    (() => {
      for (const k of ['PublicKeyCredential', 'AuthenticatorResponse', 'AuthenticatorAttestationResponse', 'AuthenticatorAssertionResponse']) delete window[k];
      const c = window.CredentialsContainer && CredentialsContainer.prototype;
      if (!c) return;
      for (const k of ['get', 'create']) {
        const real = c[k];
        c[k] = function (o) {
          return o && o.publicKey ? Promise.reject(new DOMException('Passkeys are not supported', 'NotSupportedError')) : real.apply(this, arguments);
        };
      }
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false)
}
