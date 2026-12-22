import WebKit

/// Answers "reject" on cookie banners, so nobody has to. Never "accept": a banner without a way to refuse stays for the user.
/// Known banner makers by their button, the rest by its words, and only inside something that talks about cookies.
@MainActor
enum CookieBanners {
    static let key = "cookieBanners"

    /// nil when it is off. Sites where the user turned blocking off are left alone.
    static var script: WKUserScript? {
        guard Prefs.on(key) else { return nil }
        let off = String(decoding: try! JSONEncoder().encode(SiteControls.hosts(.adblockOff)), as: UTF8.self)
        return WKUserScript(source: js(off), injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient)
    }

    private static func js(_ off: String) -> String { #"""
    (() => {
      if (\#(off).includes(location.hostname.replace(/^www\./, ''))) return;
      const known = ['#onetrust-reject-all-handler', '.ot-pc-refuse-all-handler', '#CybotCookiebotDialogBodyButtonDecline', '#CybotCookiebotDialogBodyLevelButtonLevelOptinDeclineAll',
        '#didomi-notice-disagree-button', '.didomi-continue-without-agreeing', '[data-testid="uc-deny-all-button"]', '#uc-btn-deny-banner', '.cky-btn-reject', '.cmplz-btn.cmplz-deny',
        '.osano-cm-denyAll', '.iubenda-cs-reject-btn', '#tarteaucitronAllDenied2', '.fc-cta-do-not-consent', '#axeptio_btn_dismiss', '#hs-eu-decline-button', '#ccc-reject-settings',
        '.sp_choice_type_13', '#cookiescript_reject', 'button[data-cookiefirst-action="reject"]', '.cmpboxbtnno', '.klaro .cn-decline', '#truste-consent-required', 'button#W0wltc'].join(',');
      const words = new RegExp('^(' + [
        '(reject|decline|deny|refuse)( all)?( (optional|non-essential|unnecessary|additional))?( cookies)?', '(use |allow |accept )?(only )?(strictly )?(necessary|essential|required)( cookies)?( only)?',
        'continue without (accepting|agreeing|consent)', 'no,? thank(s| you)', 'do not (consent|accept)', "i (do not|don't) (accept|agree|consent)",
        '(alle )?(cookies )?ablehnen', '(nur|ausschließlich) (technisch )?(notwendige|erforderliche|essenzielle)( cookies)?( akzeptieren| zulassen)?', '(tout |je )?refuser( tout| tous les cookies)?', 'continuer sans accepter',
        'rechazar( todo| todas)?( las cookies| cookies)?', '(solo|sólo) (las )?necesarias', 'rifiuta( tutto| tutti)?( i cookie)?', 'continua senza accettare', '(rejeitar|recusar)( tudo| todos)?( os)?( cookies)?',
        '(alles |alle cookies )?(weigeren|afwijzen)', 'odrzuć( wszystkie| wszystko)?', 'tümünü reddet', 'reddet',
        '(отклонить|отказаться|запретить)( от)?( вс[её]| всех)?( cookie| cookies| куки)?', 'только (необходимые|обязательные|технические)( cookie| cookies| куки)?', 'не принимать', 'відхилити( все| всі)?'
      ].join('|') + ')$');
      const about = /cookie|куки|печив/i, holder = /cookie|consent|gdpr|cmp|privacy|banner/i;
      const seen = e => e.getClientRects().length > 0 && getComputedStyle(e).visibility !== 'hidden';
      const inBanner = e => {
        for (let p = e.parentElement || e.getRootNode().host, n = 0; p && p !== document.body && p !== document.documentElement && n < 12; p = p.parentElement || p.getRootNode().host, n++) {
          const said = p.innerText || '';
          if (said.length > 6000) return false;
          if (about.test(said) && (['fixed', 'sticky'].includes(getComputedStyle(p).position) || p.matches('dialog, [role=dialog], [role=alertdialog], [aria-modal=true]') || holder.test(p.id + ' ' + p.getAttribute('class')))) return true;
        }
        return window !== top && about.test((document.body.innerText || '').slice(0, 6000)); // a banner in a frame of its own
      };
      const answer = () => {
        if (innerWidth < 200 || innerHeight < 60) return false; // a frame not shown yet, or a counter's
        const roots = [document, ...[...document.querySelectorAll('#usercentrics-root, #usercentrics-cmp-ui, #cmpwrapper, [id*=cookie i], [class*=cookie i], [id*=consent i]')].map(e => e.shadowRoot).filter(Boolean)];
        for (const r of roots) { const b = [...r.querySelectorAll(known)].find(seen); if (b) return b.click(), true; }
        for (const r of roots) for (const e of r.querySelectorAll('button, [role=button], a, input[type=button], input[type=submit]')) {
          const said = (e.value && e.matches('input') ? e.value : e.textContent).trim();
          if (said.length > 2 && said.length < 50 && words.test(said.toLowerCase().replace(/’/g, "'").replace(/\s+/g, ' ').replace(/[.!]$/, '')) && seen(e) && inBanner(e)) return e.click(), true;
        }
        return false;
      };
      // Banners come late; after the first seconds nobody is asked any more, and nothing keeps running.
      let left = [150, 600, 1200, 2000, 3500];
      const look = () => { if (!answer() && left.length) setTimeout(look, left.shift()); };
      look();
    })();
    """# }
}
