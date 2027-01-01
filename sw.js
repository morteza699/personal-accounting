/* حسابداری زیار — Service Worker آفلاین‌اول (بدون هیچ CDN خارجی) */
const CACHE_NAME = 'personal-accounting-v32';
const NAV_NETWORK_TIMEOUT_MS = 2000;
const APP_SHELL = [
  './',
  './index.html',
  './manifest.json',
  './icon.svg',
  './icon.svg?v=4',
  './icon-192.png',
  './icon-512.png',
  './icon-512-maskable.png',
  './apple-touch-icon.png',
  './apple-touch-icon.png?v=4',
  './assets/hero-card-bg.jpg?v=4',
  './assets/lock-backdrop.jpg?v=4',
  // v22 — لوگوهای واقعی SVG بانک‌های ایرانی (۱۰۰٪ محلی و آفلاین، بدون هیچ CDN)
  './assets/banks/melli.svg',
  './assets/banks/mellat.svg',
  './assets/banks/resalat.svg',
  './assets/banks/tejarat.svg',
  './assets/banks/saderat.svg',
  './assets/banks/sepah.svg',
  './assets/banks/pasargad.svg',
  './assets/banks/saman.svg',
  './assets/banks/parsiyan.svg',
  './assets/banks/ayandeh.svg',
  './assets/banks/keshavarzi.svg',
  './assets/banks/maskan.svg',
  './assets/banks/refah.svg',
  './assets/banks/mehriran.svg',
  './assets/banks/eghtesadnovin.svg',
  './assets/banks/sina.svg',
  './assets/banks/blu.svg',
  './assets/banks/postbank.svg',
  './assets/banks/gardeshgari.svg',
  './assets/banks/khavarmiane.svg',
  './assets/banks/sarmayeh.svg',
  './assets/banks/taavon.svg',
  './assets/banks/karafarin.svg',
  './assets/banks/iranzamin.svg',
  './assets/banks/hekmat.svg',
  './assets/banks/ghavamin.svg',
  './assets/banks/ansar.svg',
  './assets/banks/day.svg',
  './assets/banks/shahr.svg',
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then((cache) => cache.addAll(APP_SHELL).catch(() => {}))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE_NAME).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;

  let url;
  try { url = new URL(req.url); } catch (e) { return; }
  // درخواست‌های Supabase (دامنهٔ دیگر) و هر مبدأ خارجی هرگز کش نمی‌شوند
  if (url.origin !== self.location.origin) return;

  // صفحه‌ها: شبکه با مهلت ۲ ثانیه؛ اگر شبکه کند/قطع بود فوراً نسخهٔ کش‌شده
  // (شبکه‌های فیلترشده یا بسیار کند نباید باز شدن اپ را معلق کنند)
  if (req.mode === 'navigate') {
    // نسخهٔ کش‌شدهٔ پوستهٔ اپ (index.html یا خود ./)
    const cachedShell = caches.match('./index.html')
      .then((r) => r || caches.match('./'))
      .catch(() => null);

    // درخواست شبکه از همان لحظه شروع می‌شود؛ اگر موفق باشد (حتی دیرتر از ۲ ثانیه)
    // در پس‌زمینه ./index.html کش را بی‌صدا تازه می‌کند
    const network = fetch(req)
      .then((res) => {
        if (!res || !res.ok) return res;
        const copy = res.clone();
        return caches.open(CACHE_NAME)
          .then((cache) => cache.put('./index.html', copy))
          .catch(() => {})
          .then(() => res);
      })
      .catch(() => null);

    // اگر پاسخ بعد از جواب‌دادن از کش برسد، service worker تا پایان تازه‌سازی کش زنده بماند
    event.waitUntil(network);

    event.respondWith(
      cachedShell.then((cached) => {
        if (!cached) {
          // اولین بازدید همیشگی (هنوز نسخهٔ کش‌شده نداریم): منتظر شبکه می‌مانیم
          return network.then((res) => res || Response.error());
        }
        // نسخهٔ کش داریم: حداکثر ۲ ثانیه منتظر شبکه؛ بعد از آن فوراً کش
        return new Promise((resolve) => {
          let done = false;
          const timer = setTimeout(() => {
            if (done) return;
            done = true;
            resolve(cached);
          }, NAV_NETWORK_TIMEOUT_MS);
          network.then((res) => {
            if (done) return; // دیر رسید؛ کش قبلاً جواب داده و کش در پس‌زمینه تازه می‌شود
            done = true;
            clearTimeout(timer);
            resolve(res && res.ok ? res : cached);
          });
        });
      })
    );
    return;
  }

  // دارایی‌های ثابت: از کش، در پس‌زمینه تازه‌سازی
  event.respondWith(
    caches.match(req).then((cached) => {
      const network = fetch(req)
        .then((res) => {
          if (res && res.ok) {
            const copy = res.clone();
            caches.open(CACHE_NAME).then((cache) => cache.put(req, copy)).catch(() => {});
          }
          return res;
        })
        .catch(() => cached);
      return cached || network;
    })
  );
});
