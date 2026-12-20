// Makes the browser check GitHub Pages for a newer copy of each file on every load.
// GitHub Pages tells browsers to reuse files for 10 minutes (Cache-Control: max-age=600),
// so without this a deploy can stay hidden until that runs out.
// 'no-cache' still sends the ETag, so unchanged files come back as a small 304 response.
self.addEventListener('install', function (event) {
  self.skipWaiting();
});

self.addEventListener('activate', function (event) {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('fetch', function (event) {
  var req = event.request;
  if (req.method !== 'GET') return;
  var url = new URL(req.url);
  if (url.origin !== self.location.origin) return;
  event.respondWith(
    fetch(req.url, { cache: 'no-cache', credentials: 'same-origin' }).catch(function () {
      return fetch(req);
    })
  );
});