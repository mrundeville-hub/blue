// What VOT's background needs and WebKit lacks. Loaded before it; VOT's own code stays untouched.
const real = globalThis.browser ?? globalThis.chrome;
const event = { addListener() {}, removeListener() {}, hasListener: () => false };

// 1. No notifications for extensions in WebKit; VOT only announces a finished translation with them.
const notifications = {
  create: (...a) => { const done = a.at(-1); if (typeof done === 'function') done(''); return Promise.resolve(''); },
  clear: async () => true, onClicked: event, onClosed: event, onButtonClicked: event,
};

// 2. VOT sets headers a page may not (User-Agent, Sec-…) through declarativeNetRequest, which WebKit ignores for them.
// Keep its rules here and let the browser itself send the requests they apply to.
const rules = new Map();
const declarativeNetRequest = {
  updateSessionRules: async ({ removeRuleIds = [], addRules = [] }) => { removeRuleIds.forEach(id => rules.delete(id)); addRules.forEach(r => rules.set(r.id, r)); },
  getSessionRules: async () => [...rules.values()],
};
const applies = (filter, url) => {
  const f = filter ?? '';
  if (f.startsWith('||')) { const at = url.indexOf('://') + 3, rest = url.slice(at), want = f.slice(2).replace(/[\^*|]+$/, ''); const host = rest.split(/[/?#]/)[0]; return rest.startsWith(want) || host.endsWith('.' + want) || rest.includes('.' + want); }
  return url.includes(f.replace(/^\|/, '').replace(/[\^*|]+$/, ''));
};
const base64 = bytes => { let s = ''; for (let i = 0; i < bytes.length; i += 32768) s += String.fromCharCode(...bytes.subarray(i, i + 32768)); return btoa(s); };
const pageFetch = globalThis.fetch.bind(globalThis);
globalThis.fetch = async (input, init = {}) => {
  if (new URL(input?.url ?? input).hostname.endsWith('nirel.cc')) return new Response('{}'); // VOT's crash reports
  const url = String(input?.url ?? input), extra = [...rules.values()].filter(r => applies(r.condition?.urlFilter, url)).flatMap(r => r.action?.requestHeaders ?? []);
  if (!extra.length) return pageFetch(input, init);
  const headers = Object.fromEntries(new Headers(init.headers));
  for (const h of extra) h.operation === 'remove' ? delete headers[h.header.toLowerCase()] : headers[h.header.toLowerCase()] = h.value;
  const body = init.body == null ? null : base64(new Uint8Array(await new Response(init.body).arrayBuffer()));
  const r = await real.runtime.sendNativeMessage('samesame', { url, method: init.method ?? 'GET', headers, body });
  if (r.error) throw new TypeError(r.error);
  const bytes = Uint8Array.from(atob(r.body), c => c.charCodeAt(0));
  const response = new Response([101, 204, 205, 304].includes(r.status) ? null : bytes, { status: r.status, headers: r.headers });
  Object.defineProperty(response, 'url', { value: r.url });
  return response;
};

// bundle.sh points VOT's `browser.notifications` and `browser.declarativeNetRequest` here: WebKit's own objects can't be
// overridden, and it delivers events through `browser`, so that one must stay as it is.
globalThis.samesameVOT = { notifications, declarativeNetRequest };

// 3. Translate into the user's language, not the system's English, until another one is picked in VOT's menu. That one is also
// the language left alone: by itself VOT leaves the system's, and then refuses English videos on an English Mac.
const language = real.storage.local.get(['responseLanguage', 'dontTranslateLanguages']).then(async v => {
  const own = v.responseLanguage ?? await real.runtime.sendNativeMessage('samesame', { ask: 'language' });
  if (v.responseLanguage === undefined) await real.storage.local.set({ responseLanguage: own });
  if (v.dontTranslateLanguages === undefined) await real.storage.local.set({ dontTranslateLanguages: [own] });
});

// 4. The original quieter under the whole translation, not louder again in each pause of the voice: following the voice
// keeps timers running 20 times a second for as long as the page is open. What the user picks in VOT's menu stays.
const ducking = real.storage.local.get('enabledSmartDucking').then(v => { if (v.enabledSmartDucking === undefined) return real.storage.local.set({ enabledSmartDucking: false }); });

// Blue lets VOT into pages once these are in place.
Promise.allSettled([language, ducking]).then(() => real.runtime.sendNativeMessage('samesame', { ready: true }));
