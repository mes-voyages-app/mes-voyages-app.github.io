/* Follow Me : ouverture sans internet. Changer V à chaque mise à jour. */
const V='voyages-17',F=['./','index.html','terre.js','video.js','resa.js','manifest.webmanifest','icone-192.png','icone-512.png'];
self.addEventListener('install',e=>e.waitUntil(caches.open(V).then(c=>c.addAll(F.map(f=>new Request(f,{cache:'reload'})))).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(n=>n.startsWith('voyages-')&&n!==V).map(n=>caches.delete(n)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{
  const u=new URL(e.request.url);
  /* Fichier ou texte envoyé depuis une autre application avec « Partager » */
  if(e.request.method==='POST'&&u.origin===location.origin&&u.pathname.endsWith('/partage')){e.respondWith((async()=>{try{const d=await e.request.formData(),F=d.getAll('fichiers').filter(f=>f&&f.size).slice(0,6);await caches.delete('fm-partage');const c=await caches.open('fm-partage');await Promise.all(F.map((f,i)=>c.put('f'+i,new Response(f,{headers:{'content-type':f.type}}))));await c.put('liste',new Response(JSON.stringify({n:F.length,noms:F.map(f=>f.name),texte:['titre','texte','lien'].map(k=>d.get(k)||'').filter(Boolean).join('\n')})))}catch{}return Response.redirect('./#recu',303)})());return}
  if(e.request.method!=='GET')return;
  if(u.origin===location.origin){
    const R=new URL('./',location).pathname,app=u.pathname===R||u.pathname===R+'index.html';
    if(e.request.mode==='navigate')e.respondWith(fetch(u.href,{cache:'no-cache'}).then(r=>{if(r.ok&&app){const c=r.clone();caches.open(V).then(q=>q.put('./',c))}return r}).catch(()=>caches.match('./',{cacheName:V})));
    else if(u.pathname.endsWith('/sw.js')||u.pathname.includes('/base/'))return;
    else e.respondWith(caches.match(e.request,{cacheName:V}).then(r=>r||fetch(e.request).then(q=>{if(q.ok&&/\.(js|mjs|wasm|png)$/.test(u.pathname)){const k=q.clone();caches.open(V).then(c=>c.put(e.request,k))}return q})));
  }else if(/fonts\.(googleapis|gstatic)\.com$/.test(u.hostname))
    e.respondWith(caches.open(V).then(c=>c.match(e.request).then(r=>r||fetch(e.request).then(q=>{c.put(e.request,q.clone());return q}))));
});
/* Notification de l'instant du jour */
self.addEventListener('push',e=>e.waitUntil(self.registration.showNotification('L\'instant du jour',{body:'C\'est le moment ! 2 minutes pour une photo devant vous, puis un selfie.',icon:'icone-192.png',tag:'instant',renotify:true,vibrate:[200,100,200]})));
self.addEventListener('notificationclick',e=>{e.notification.close();e.waitUntil(self.clients.matchAll({type:'window',includeUncontrolled:true}).then(async L=>{const c=L.find(x=>new URL(x.url).pathname===new URL('./',self.location).pathname);if(c){try{await c.focus()}catch{}c.postMessage('instant');return}return self.clients.openWindow('./#instant')}))});
