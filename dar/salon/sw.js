// Prévient quand quelqu'un écrit dans le salon. La notification ne dit jamais le contenu du message.
self.addEventListener('install',()=>self.skipWaiting());
self.addEventListener('activate',e=>e.waitUntil(clients.claim()));
self.addEventListener('push',e=>{let d={};try{d=e.data.json()}catch{}
 e.waitUntil((async()=>{const l=await clients.matchAll({type:'window'});if(l.some(c=>c.visibilityState==='visible'))return registration.showNotification('Salon de famille',{body:(d.t||'')+' '+(d.m||''),tag:'salon',silent:true,icon:'icone-192.png'});
 return registration.showNotification('Salon de famille',{body:(d.t||'La famille')+' '+(d.m||'a écrit'),tag:'salon',renotify:true,icon:'icone-192.png'})})())});
self.addEventListener('notificationclick',e=>{e.notification.close();e.waitUntil((async()=>{
 const l=await clients.matchAll({type:'window',includeUncontrolled:true});const c=l.find(x=>x.url.includes('/salon/'));if(c)return c.focus();
 const r=await(await caches.open('dar-salon')).match('jeton').catch(()=>null),j=r?await r.text():'';return clients.openWindow('./'+(j?'#'+j:''))})())});
