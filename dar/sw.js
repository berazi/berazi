// Reçoit l'appel de Hadj quand l'appli est fermée, et l'ouvre quand on touche la notification.
self.addEventListener('install',()=>self.skipWaiting());
self.addEventListener('activate',e=>e.waitUntil(clients.claim()));
self.addEventListener('push',e=>{let d={};try{d=e.data.json()}catch{}
 e.waitUntil(registration.showNotification(d.t||'Hadj',{body:d.m||'',tag:d.g||'hadj',renotify:true,icon:'icone-192.png'}))});
self.addEventListener('notificationclick',e=>{e.notification.close();e.waitUntil((async()=>{
 const l=await clients.matchAll({type:'window',includeUncontrolled:true});if(l[0])return l[0].focus();
 const r=await(await caches.open('dar')).match('jeton').catch(()=>null),j=r?await r.text():'';return clients.openWindow('./'+(j?'#'+j:''))})())});
