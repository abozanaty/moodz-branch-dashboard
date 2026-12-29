/* M-Daily is an online app; never cache authenticated API responses or stale pages. */
self.addEventListener("install",event=>event.waitUntil(self.skipWaiting()));
self.addEventListener("activate",event=>event.waitUntil((async()=>{const keys=await caches.keys();await Promise.all(keys.filter(k=>k.startsWith("m-daily-")).map(k=>caches.delete(k)));await self.clients.claim()})()));
