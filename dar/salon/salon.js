// Le salon de famille, sur les téléphones. Aucune clé ici : tout vient du lien personnel, après le #.
// La conversation est gardée dans la box de Hadj ; les relais ne voient que du texte chiffré.
(async()=>{
const VAPID='BFxIvsf3nxOYHOL4REa8rYlmthmjURJi0rV_WEJ7lAUxiNYV9tu1pwBxf6zqlj4Blv9jzGPgqiPvoYysXKXmUwg',RELAIS=window.RELAIS_ESSAI||['wss://broker.emqx.io:8084/mqtt','wss://broker.hivemq.com:8884/mqtt'];
const q=i=>document.getElementById(i),T=new TextEncoder(),D=new TextDecoder(),ech=t=>String(t??'').replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';');
const iOS=/iPhone|iPad|iPod/.test(navigator.userAgent)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1),installee=matchMedia('(display-mode: standalone)').matches||navigator.standalone===true;
const lire=k=>{try{return localStorage.getItem(k)||''}catch{return''}},garder=(k,v)=>{try{localStorage.setItem(k,v)}catch{}};
const valable=t=>/([0-9a-f]{32})\.Photos\.([^#\s;]+)/.exec(t||''),entree=h=>{q('entree').hidden=false;q('entree').innerHTML='<div><img src="icone-180.png" alt="">'+h+'</div>'};
// ---------- Le lien personnel ----------
let v=valable(location.hash)||valable(lire('salon'))||valable(decodeURIComponent((document.cookie.match(/(?:^|; )darsalon=([^;]*)/)||[])[1]||''));
if(!v)try{const r=await(await caches.open('dar-salon')).match('jeton');if(r)v=valable(await r.text())}catch{}
if(!v){entree('<h1>Le salon de famille</h1><p>Colle ici le lien personnel reçu sur WhatsApp.</p><input id="colle" style="font-size:16px;letter-spacing:0" autocapitalize="off" autocorrect="off" placeholder="https://…"><button class="gros" id="va">Continuer</button>');q('va').onclick=()=>{const x=valable(q('colle').value);if(x){location.hash=x[0];location.reload()}};return}
const brut=v[0],jeton=v[1];let nom='';try{nom=decodeURIComponent(v[2]).slice(0,14)}catch{}
garder('salon',brut);document.cookie='darsalon='+encodeURIComponent(brut)+';max-age=31536000;path='+location.pathname+';secure;samesite=strict';try{await(await caches.open('dar-salon')).put('jeton',new Response(brut))}catch{}
if(location.hash.slice(1)!==brut)history.replaceState(null,'','#'+brut);
if(!window.CompressionStream||!crypto.subtle)return entree('<h1>Téléphone trop ancien</h1><p>Mets à jour ton téléphone (iOS 16.4 au minimum), puis rouvre ce lien.</p>');
if(iOS&&!installee&&!sessionStorage.getItem('sans'))await new Promise(s=>{entree(`<h1>Salam ${ech(nom)} !</h1><p>Pose le salon sur ton iPhone pour être prévenu quand la famille écrit.</p><ol><li>Dans <b>Safari</b>, touche le bouton Partager.</li><li>Touche <b>Sur l’écran d’accueil</b>, puis <b>Ajouter</b>.</li><li>Ouvre la nouvelle icône <b>Salon</b>.</li></ol><button class="gros g2" id="sans">Continuer sans installer</button>`);q('sans').onclick=()=>{sessionStorage.setItem('sans','1');s()}});
// ---------- Chiffrement, le même que sur la télé ----------
const hache=async t=>new Uint8Array(await crypto.subtle.digest('SHA-256',T.encode(t))),hexa=(b,n)=>[...b.slice(0,n)].map(x=>x.toString(16).padStart(2,'0')).join(''),hasard=n=>hexa(crypto.getRandomValues(new Uint8Array(n)),n);
const CANAL='dar/dar-v-'+hexa(await hache('visio:'+jeton),14),CLE=await crypto.subtle.importKey('raw',await hache('cle:'+jeton),'AES-GCM',false,['encrypt','decrypt']);
const passer=async(b,f)=>new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(f)).arrayBuffer());
const b64=b=>{let s='';for(let i=0;i<b.length;i+=8192)s+=String.fromCharCode(...b.subarray(i,i+8192));return btoa(s)},d64=t=>Uint8Array.from(atob(t),c=>c.charCodeAt(0));
async function chiffrer(o){const iv=crypto.getRandomValues(new Uint8Array(12)),x=new Uint8Array(await crypto.subtle.encrypt({name:'AES-GCM',iv},CLE,await passer(T.encode(JSON.stringify(o)),new CompressionStream('deflate-raw')))),r=new Uint8Array(12+x.length);r.set(iv);r.set(x,12);return b64(r)}
async function dechiffrer(t){try{const a=d64(t);return JSON.parse(D.decode(await passer(new Uint8Array(await crypto.subtle.decrypt({name:'AES-GCM',iv:a.slice(0,12)},CLE,a.slice(12))),new DecompressionStream('deflate-raw'))))}catch{return null}}
const sw=await navigator.serviceWorker?.register('sw.js').catch(()=>null),possible=()=>!!(sw?.pushManager&&window.Notification);
// ---------- Les deux relais ----------
const vus=[];async function arrive(t){if(vus.includes(t))return;vus.push(t);if(vus.length>80)vus.shift();const m=await dechiffrer(t);if(m&&m.q==='tv'&&Math.abs(Date.now()-m.h)<180000)recu(m)}
class Relais{
 constructor(u){this.u=u;this.essais=0;this.ouvrir()}
 ouvrir(){clearTimeout(this.t);clearInterval(this.p);this.pret=false;this.tampon=new Uint8Array(0);const w=this.w=new WebSocket(this.u,'mqtt');w.binaryType='arraybuffer';
  w.onopen=()=>this.paquet(0x10,[...this.mot('MQTT'),4,2,0,90,...this.mot('dar'+hexa(crypto.getRandomValues(new Uint8Array(9)),9))]);
  w.onmessage=e=>{if(w===this.w)this.lire(new Uint8Array(e.data))};
  w.onclose=()=>{if(w!==this.w)return;this.pret=false;clearInterval(this.p);if(document.visibilityState==='visible'||etat!=='repos')this.t=setTimeout(()=>this.ouvrir(),Math.min(15000,1000*2**this.essais++))}}
 mot(t){const b=T.encode(t);return[b.length>>8,b.length&255,...b]}
 paquet(type,c){const l=[];let n=c.length;do{const x=n%128;n=n>>7;l.push(n?x|128:x)}while(n);try{this.w.send(new Uint8Array([type,...l,...c]))}catch{}}
 lire(b){const t=new Uint8Array(this.tampon.length+b.length);t.set(this.tampon);t.set(b,this.tampon.length);let i=0;
  for(;;){let n=0,m=1,j=i+1,x;if(j>=t.length)break;do{x=t[j++];n+=(x&127)*m;m*=128}while(x&128&&j<t.length);if(x&128||j+n>t.length)break;this.recu(t[i],t.slice(j,j+n));i=j+n}
  this.tampon=t.slice(i)}
 recu(type,d){if(type>>4===2&&d[1]===0)this.paquet(0x82,[0,1,...this.mot(CANAL+'/tel'),0]);
  else if(type>>4===9){this.pret=true;this.essais=0;this.p=setInterval(()=>this.paquet(0xC0,[]),30000);pretes()}
  else if(type>>4===3){const l=d[0]<<8|d[1];arrive(D.decode(d.slice(2+l+(type&6?2:0))))}}
 envoyer(t){if(this.pret)this.paquet(0x30,[...this.mot(CANAL+'/tv'),...T.encode(t)]);return this.pret}
}
const tel=hasard(6),cleCode='photos:'+nom;let code=lire(cleCode);
async function poster(o){const t=await chiffrer({...o,de:nom,c:tel,code,q:'tel',h:Date.now()});let ok=false;for(const r of relais)ok=r.envoyer(t)||ok;return ok}
function pretes(){poster({k:'bonjour'})}
const etat='repos',relais=RELAIS.map(u=>new Relais(u));
document.addEventListener('visibilitychange',()=>{if(document.visibilityState!=='visible')return;for(const r of relais)if(r.w.readyState>1){r.essais=0;r.ouvrir()}if(dedans)relire()});
// ---------- Entrer : le même code que pour les photos ----------
let dedans=false,la=Date.now(),essai='',ecran='';
const sel=c=>hache('photos:'+nom+':'+c).then(x=>hexa(x,32));
function demanderCode(x){if(ecran===x&&x!=='faux')return;ecran=x;
 if(x==='inconnu')return entree('<h1>Ce lien a changé</h1><p>Demande à Miloud de t’en envoyer un nouveau.</p>');
 if(x==='absent')return entree(`<h1>Salam ${ech(nom)} !</h1><p>La box de Hadj ne répond pas. Elle est peut-être éteinte. Garde cette page ouverte, elle s’ouvrira toute seule.</p>`);
 entree(`<h1>Salam ${ech(nom)} !</h1><p>${{nouveau:'Choisis un code à 4 chiffres. Il protège tes messages : garde-le pour toi.',code:'Tape ton code à 4 chiffres, le même que pour les photos.',faux:'Ce n’est pas le bon code. Oublié ? Miloud peut le remettre à zéro.',attente:'Trop d’essais. Attends une minute.'}[x]||'Connexion à la box…'}</p><input id="pn" type="text" inputmode="numeric" autocomplete="off" maxlength="4" aria-label="Code à 4 chiffres" style="-webkit-text-security:disc"><button class="gros" id="pv">Entrer</button>`);
 q('pv').onclick=async()=>{const c=q('pn').value.trim();if(!/^\d{4}$/.test(c))return;essai=c;code=await sel(c);poster({k:x==='nouveau'?'choisir':'bonjour'})};q('pn').onkeydown=e=>{if(e.key==='Enter')q('pv').click()}}
entree(`<h1>Salam ${ech(nom)} !</h1><p>Connexion à la box…</p>`);
setInterval(()=>{if(document.visibilityState!=='visible')return;poster({k:'bonjour'});const loin=Date.now()-la>45000;if(!dedans&&loin)demanderCode('absent');dire(dedans&&loin?'La box de Hadj ne répond pas. Tes messages partiront quand elle reviendra.':'')},15000);
const dire=t=>{q('etat').textContent=t;q('etat').hidden=!t};
function entrer(){dedans=true;garder(cleCode,code);q('entree').hidden=true;q('app').hidden=false;relire();notifs()}
// ---------- Demandes et réponses ----------
const att={};const demander=(cle,o,ms=8000,fois=4)=>new Promise(async r=>{for(let t=0;t<fois;t++){const m=await new Promise(f=>{const h=setTimeout(()=>f(null),ms);att[cle]=x=>{clearTimeout(h);f(x)};poster(o)});if(m){delete att[cle];return r(m)}}delete att[cle];r(null)});
function recu(m){
 if(m.k==='la'&&m.c===tel){la=Date.now();if(m.droit==='ok'){if(!dedans)entrer();return}if(dedans)return;if(m.droit==='faux'){code='';garder(cleCode,'');demanderCode(essai?'faux':'code');essai=''}else if(!(ecran==='faux'&&m.droit==='code'))demanderCode(m.droit);return}
 if(!dedans)return;la=Date.now();
 if(m.k==='s.neuf'){if(rev&&m.rev>rev+1)relire();rev=m.rev;poserM(m.m);return rendre(m.m.de===nom)}
 if(m.k==='s.ote'){rev=m.rev;M.delete(m.id);return rendre()}
 if(m.k==='s.lu'){LU[m.de]=m.id;return rendre()}
 if(m.c!==tel)return;const k={'s.page':'page','s.ok':'ok'+m.cl,'s.recu':m.p+'/'+m.i,'s.vue':m.f+'/'+m.i}[m.k];att[k]?.(m)}
// ---------- La conversation ----------
const M=new Map();let LU={},rev=0,plus=false,enCours=false;const poserM=m=>{if(m&&m.id)M.set(m.id,m)};
async function relire(avant){if(enCours)return;enCours=true;const m=await demander('page',{k:'s.lire',...(avant?{avant}:{})});enCours=false;if(!m)return;if(!avant){for(const id of[...M.keys()])if(m.m.length&&id>=m.m[0].id)M.delete(id);plus=m.plus}else plus=m.plus;rev=m.rev;LU=m.lu||{};m.m.forEach(poserM);rendre(false,!!avant)}
setInterval(()=>{if(dedans&&document.visibilityState==='visible')relire()},90000);
const TE=['#9d2f6b','#15508c','#8a5a0a','#0f766e','#5b2a86','#94421c','#2c4a5a','#7a2330'],teinte=n=>TE[[...n].reduce((a,c)=>a*31+c.charCodeAt(0)>>>0,7)%TE.length];
const DOUAS={iftar:['ذَهَبَ الظَّمَأُ وَابْتَلَّتِ الْعُرُوقُ وَثَبَتَ الْأَجْرُ إِنْ شَاءَ اللَّهُ','La soif est partie, et la récompense est acquise si Allah le veut.'],pardon:['اللَّهُمَّ إِنَّكَ عَفُوٌّ تُحِبُّ الْعَفْوَ فَاعْفُ عَنِّي','Ô Allah, Tu aimes pardonner, alors pardonne-moi.'],parents:['رَبِّ ارْحَمْهُمَا كَمَا رَبَّيَانِي صَغِيرًا','Seigneur, fais miséricorde à mes parents comme ils m’ont élevé petit.','017024'],bien:['رَبَّنَا آتِنَا فِي الدُّنْيَا حَسَنَةً وَفِي الْآخِرَةِ حَسَنَةً وَقِنَا عَذَابَ النَّارِ','Seigneur, donne-nous le bien ici-bas et dans l’au-delà.','002201']};
const jour=t=>new Intl.DateTimeFormat('fr-FR',{weekday:'long',day:'numeric',month:'long'}).format(t),heure=t=>new Intl.DateTimeFormat('fr-FR',{hour:'2-digit',minute:'2-digit'}).format(t),jourD=d=>jour(new Date(d+'T12:00'));
const attente=[];// ce qui part, affiché tout de suite
function corps(x){const e=ech(x.x);
 if(x.t==='photo')return`<button class="vp" data-v="${x.f}"><img class="ph" alt="Photo de ${ech(x.de)}" data-mini="${x.f}"></button>${x.x?`<div class="in">${e}</div>`:''}`;
 if(x.t==='video')return`<button class="vp vid" data-v="${x.f}"><img class="ph" alt="Vidéo de ${ech(x.de)}" data-mini="${x.f}"></button>${x.x?`<div class="in">${e}</div>`:''}`;
 if(x.t==='vocal')return`<button class="vo" data-son="${x.f}" aria-label="Écouter le message"><b>▶</b><i></i><span>${x.s||1} s</span></button>`;
 if(x.t==='doua')return`<div class="ar" lang="ar">${DOUAS[x.x]?.[0]||''}</div><div>${DOUAS[x.x]?.[1]||''}</div>`;
 if(x.t==='doc')return`<button data-doc="${x.f}" data-n="${e}">📄 <u>${e||'Document'}</u></button>`;
 if(x.t==='rdv')return`<b>📅 ${e}</b><br>${jourD(x.d)} à ${ech(x.hh)}`;
 if(x.t==='sond'){const o=Object.entries(x.v||{});return`<b>${e}</b>${x.o.map((y,i)=>`<button class="ch ${x.v?.[nom]===i?'on':''}" data-vote="${i}"><span>${ech(y)}</span><b>${o.filter(z=>z[1]===i).length}</b></button>`).join('')}`}
 if(x.t==='soin'){const peut=nom==='Abdel'||x.av===nom;return`<span class="t">🩺 ${e}</span><br>${jourD(x.d)} à ${ech(x.hh)}${x.ou?'<br>'+ech(x.ou):''}${x.av?`<p style="margin:10px 0 0;font-weight:700">✅ ${x.av===nom?'Tu t’en occupes':ech(x.av)+' s’en occupe'}</p>`:`<button class="gros" data-prendre>Je m’en occupe</button>`}${x.av===nom?'<button class="gros g2" data-lacher>Je ne peux plus</button>':''}${peut&&x.or?`<button class="gros" data-ordo>Voir l’ordonnance${x.or>1?' ('+x.or+')':''}</button>`:''}${peut?`<button class="gros g2" data-plusordo>📷 Ajouter l’ordonnance ou la convocation</button>`:x.or?'<p style="margin:8px 0 0;font-size:13px">Ordonnance envoyée à la personne qui emmène.</p>':''}`}
 return e.replace(/https?:\/\/[^\s<&]+/g,u=>`<a href="${u}" target="_blank" rel="noopener noreferrer" style="color:inherit">${u}</a>`)}
function rendre(bas,garde){const f=q('fil'),pres=bas||f.scrollHeight-f.scrollTop-f.clientHeight<140,h0=f.scrollHeight,l=[...M.values()].sort((a,b)=>a.id-b.id);let j='';
 const gens=[...new Set(l.filter(x=>!x.tv).map(x=>x.de))];q('sous').textContent=gens.length?gens.slice(-6).reverse().join(', '):'Messages, photos et vocaux, aussi sur la télé de Hadj';
 f.innerHTML=(plus?'<button id="plus">Messages plus anciens</button>':'')+(l.length||attente.length?'':'<p class="jour" style="margin:auto;padding:14px 20px;font-size:16px;text-align:center">Salam ! Écris le premier message. Hadj le verra sur sa télé.</p>')+l.map(x=>{const d=jour(x.h),s=d!==j?`<span class="jour">${j=d}</span>`:'',moi=x.de===nom&&!x.tv,vus=moi?Object.entries(LU).filter(([n,i])=>n!==nom&&n!=='tv'&&i>=x.id).length:0,plein=['photo','video'].includes(x.t),a=x.a||[];
  return`${s}<div class="m ${moi?'moi':''} ${x.t}" data-id="${x.id}">${moi||x.t==='soin'?'':`<span class="av" style="--c:${teinte(x.de)}">${ech(x.de[0])}</span>`}<div class="fo"><div class="bo" style="--c:${teinte(x.de)}">${plein?(moi?'':`<div class="in" style="padding-bottom:4px"><span class="de">${ech(x.de)}</span></div>`)+corps(x)+`<div class="in" style="padding-top:0"><span class="h">${heure(x.h)}${LU.tv>=x.id&&moi?' · vu sur la télé':''}</span></div>`:`<div class="in">${moi?'':`<span class="de">${ech(x.de)}${x.tv?', depuis la télé':''}</span>`}${corps(x)}<span class="h">${heure(x.h)}${moi&&LU.tv>=x.id?' · vu sur la télé':''}${vus?' · vu par '+vus:''}</span></div>`}</div>${a.length?`<span class="jm">♥ ${a.length>2?a.length:a.map(ech).join(', ')}</span>`:''}</div></div>`}).join('')+attente.map(a=>`<div class="m moi"><div class="bo"><div class="in">${ech(a.x)}<span class="h">${a.rate?'Pas parti':a.p!=null?a.p+' %':'Envoi…'}</span>${a.rate?`<button class="ch" data-re="${a.cl}">Réessayer</button>`:''}</div></div></div>`).join('');
 if(garde)f.scrollTop=f.scrollHeight-h0;else if(pres)f.scrollTop=f.scrollHeight;
 f.querySelectorAll('[data-mini]').forEach(i=>{const k=i.dataset.mini.slice(0,20)+'.mini';if(URLS[k])i.src=URLS[k];else oeil.observe(i)});
 const r=l.filter(x=>x.t==='rdv'&&new Date(x.d+'T'+x.hh)>Date.now()-36e5).sort((a,b)=>(a.d+a.hh).localeCompare(b.d+b.hh))[0];q('haut').hidden=!r;if(r)q('haut').textContent=`📅 ${jourD(r.d)} ${r.hh} : ${r.x}`;
 const max=l.at(-1)?.id||0;if(max>(LU[nom]||0)&&document.visibilityState==='visible'){LU[nom]=max;poster({k:'s.lu',id:max})}}
// ---------- Fichiers : par morceaux, l'un après l'autre ----------
const URLS={};let tour=Promise.resolve();const type=f=>f.endsWith('.mp4')?'video/mp4':f.endsWith('.webm')?'video/webm':f.endsWith('.m4a')?'audio/mp4':f.endsWith('.weba')?'audio/webm':f.endsWith('.bin')?'application/octet-stream':'image/jpeg';
async function fichier(f,dit){if(URLS[f])return URLS[f];const l=[];for(let i=0,n=1;i<n;i++){const m=await demander(f+'/'+i,{k:'s.voir',f,i});if(!m||!m.n)return'';n=m.n;l.push(d64(m.d));dit?.(Math.round(100*(i+1)/n))}return URLS[f]=URL.createObjectURL(new Blob(l,{type:type(f)}))}
let colle=true;q('fil').addEventListener('scroll',()=>{const f=q('fil');colle=f.scrollHeight-f.scrollTop-f.clientHeight<160},{passive:true});q('fil').addEventListener('load',()=>{if(colle)q('fil').scrollTop=q('fil').scrollHeight},true);
const oeil=new IntersectionObserver(l=>l.forEach(x=>{if(!x.isIntersecting)return;oeil.unobserve(x.target);const k=x.target.dataset.mini.slice(0,20)+'.mini';tour=tour.then(async()=>{const u=await fichier(k);if(u)document.querySelectorAll(`[data-mini^="${k.slice(0,20)}"]`).forEach(i=>i.src=u)})}),{rootMargin:'200px'});
async function monter(o,dit){const n=Math.ceil(o.length/60000),p=hasard(8);if(o.length>12e6)throw'lourd';for(let i=0;i<n;i++){if(!await demander(p+'/'+i,{k:'s.bout',p,i,n,d:b64(o.subarray(i*60000,(i+1)*60000))},9000,5))throw 0;dit(Math.round(100*(i+1)/n))}return p}
async function partir(a){a.rate=false;rendre(true);try{const o={...a.o};if(a.f){o.p=await monter(a.f,p=>{a.p=Math.min(99,p);rendre()})}const r=await demander('ok'+a.cl,{k:'s.dire',cl:a.cl,...o},9000,5);if(!r?.ok)throw 0;attente.splice(attente.indexOf(a),1);if(o.t==='ordo')relire()}catch(e){a.rate=true;a.p=null;if(e==='lourd'){attente.splice(attente.indexOf(a),1);alerte('Ce fichier est trop lourd. 12 Mo au maximum.')}}rendre(true)}
function envoyer(o,x,f){const a={cl:hasard(8),o,x,f};attente.push(a);return partir(a)}
const alerte=t=>{dire(t);setTimeout(()=>dire(''),5000)};
// ---------- Toucher un message ----------
q('fil').onclick=async e=>{const b=e.target.closest('button,a');if(b?.id==='plus')return relire([...M.keys()].sort((x,y)=>x-y)[0]);const z=e.target.closest('.m'),x=M.get(+z?.dataset.id),d=b?.dataset||{};
 if(d.re)return partir(attente.find(a=>a.cl===d.re));if(!x||b?.tagName==='A')return;
 if(d.v)return voir(x);if(d.son)return ecouter(b,x);if(d.doc){alerte('Téléchargement…');const u=await fichier(d.doc);if(!u)return alerte('Le document n’est pas arrivé. Réessaie.');const a=document.createElement('a');a.href=u;a.download=d.n||'document';a.click();return}
 if('vote'in d)return poster({k:'s.voter',id:x.id,o:+d.vote});
 if('prendre'in d||'lacher'in d){b.disabled=true;const cl=hasard(8),r=await demander('ok'+cl,{k:'s.prendre',cl,id:x.id,...('lacher'in d?{non:true}:{})});if(!r?.ok){alerte(r?'Quelqu’un a déjà répondu. Merci quand même !':'La box n’a pas répondu. Réessaie.');relire()}return}
 if('ordo'in d)return ordonnance(x);if('plusordo'in d){soinPour=x.id;return q('f-ordo').click()}
 if(!b)menu(x)};
function feuille(h){const f=q('feuille');f.hidden=false;f.innerHTML='<div>'+h+'</div>';f.onclick=e=>{if(e.target===f)f.hidden=true};return f}
function menu(x){const mien=x.de===nom&&!x.tv||nom==='Miloud',f=feuille(`<button class="gros" data-a="aimer">♥ ${(x.a||[]).includes(nom)?'Retirer mon j’aime':'J’aime'}</button>${x.x&&!['rire','doua'].includes(x.t)?'<button class="gros g2" data-a="copier">Copier le texte</button>':''}${mien?'<button class="gros g2" data-a="oter">Supprimer</button>':''}<button class="gros g2" data-a="x">Fermer</button>`);
 f.firstChild.onclick=async e=>{const a=e.target.dataset?.a;if(!a)return;if(a==='oter'&&!e.target.dataset.sur){e.target.dataset.sur=1;e.target.textContent='Oui, supprimer pour tout le monde';return}f.hidden=true;if(a==='aimer')poster({k:'s.aimer',id:x.id});if(a==='copier')navigator.clipboard?.writeText(x.x).catch(()=>{});if(a==='oter'){const cl=hasard(8),r=await demander('ok'+cl,{k:'s.oter',cl,id:x.id});if(!r?.ok)alerte('Le message n’a pas été supprimé. Réessaie.')}}}
function plein(h,ac){const g=q('grand');g.hidden=false;g.innerHTML=`<div class="z">${h}</div><div class="ac">${ac||''}<button data-f>Fermer</button></div>`;g.querySelector('[data-f]').onclick=()=>{g.querySelector('video')?.pause();g.hidden=true;g.innerHTML=''};return g}
async function voir(x){const g=plein('<p>Chargement…</p>',x.t==='photo'?'<button data-al>Ajouter à « Nos photos »</button>':''),u=await fichier(x.f,p=>{const t=g.querySelector('.z p');if(t)t.textContent='Chargement : '+p+' %'});if(g.hidden)return;g.querySelector('.z').innerHTML=!u?'<p>Ça n’est pas arrivé. Réessaie.</p>':x.t==='video'?`<video src="${u}" controls autoplay playsinline></video>`:`<img src="${u}" alt="Photo de ${ech(x.de)}">`;
 const al=g.querySelector('[data-al]');if(al)al.onclick=async()=>{al.disabled=true;const cl=hasard(8),r=await demander('ok'+cl,{k:'s.album',cl,id:x.id});al.textContent=r?.ok?'Ajoutée sur la télé':'Pas ajoutée, réessaie'}}
async function ordonnance(x){const g=plein('<p>Chargement…</p>'),cl=hasard(8),r=await demander('ok'+cl,{k:'s.ordo',cl,id:x.id});const l=[];for(const f of r?.l||[]){const u=await fichier(f);if(u)l.push(`<img src="${u}" alt="Ordonnance" style="max-height:none;margin-bottom:10px">`)}if(!g.hidden){const z=g.querySelector('.z');z.style.cssText='overflow:auto;display:block';z.innerHTML=l.join('')||'<p style="padding:40px;text-align:center">L’ordonnance n’est pas arrivée. Réessaie.</p>'}}
let son=null;async function ecouter(b,x){if(son){son.pause();const m=son.b;son=null;m.textContent='▶';if(m===b.querySelector('b'))return}const r=b.querySelector('b'),a=new Audio();a.b=r;son=a;r.textContent='…';const u=await fichier(x.f);if(son!==a)return;if(!u){r.textContent='▶';son=null;return alerte('Le vocal n’est pas arrivé. Réessaie.')}a.src=u;a.onended=()=>{r.textContent='▶';if(son===a)son=null};try{await a.play();r.textContent='❚❚'}catch{r.textContent='▶';son=null;alerte('Touche encore une fois pour écouter.')}}
// ---------- Écrire ----------
const mot=q('mot'),taille=()=>{mot.style.height='48px';mot.style.height=Math.min(130,mot.scrollHeight+2)+'px';const t=!!mot.value.trim();q('b-env').hidden=!t;q('b-mic').hidden=t};mot.oninput=taille;
q('b-env').onclick=()=>{const x=mot.value.trim();if(!x)return;mot.value='';taille();envoyer({t:'texte',x},x);mot.focus()};
const reduire=async(f,max=1600,ql=.82)=>{const i=await createImageBitmap(f),z=Math.min(1,max/Math.max(i.width,i.height)),c=document.createElement('canvas');c.width=Math.round(i.width*z);c.height=Math.round(i.height*z);c.getContext('2d').drawImage(i,0,0,c.width,c.height);return new Uint8Array(await(await new Promise(r=>c.toBlob(r,'image/jpeg',ql))).arrayBuffer())};
q('f-photo').onchange=async e=>{const l=[...e.target.files].slice(0,10);e.target.value='';for(const f of l)try{await envoyer({t:'photo',mini:b64(await reduire(f,360,.62))},'Photo',await reduire(f))}catch{alerte('Cette photo ne s’ouvre pas.')}};
let soinPour=0;q('f-ordo').onchange=async e=>{const f=e.target.files[0];e.target.value='';if(f)try{await envoyer({t:'ordo',id:soinPour},'Ordonnance',await reduire(f,2000,.86))}catch{alerte('Cette photo ne s’ouvre pas.')}};
q('f-doc').onchange=async e=>{const f=e.target.files[0];e.target.value='';if(!f)return;if(f.size>12e6)return alerte('Ce document est trop lourd. 12 Mo au maximum.');envoyer({t:'doc',x:f.name.slice(0,120)},f.name,new Uint8Array(await f.arrayBuffer()))};
// Une vidéo de téléphone pèse trop lourd : elle est rejouée et réenregistrée plus petite, une minute au plus.
q('f-video').onchange=async e=>{const f=e.target.files[0];e.target.value='';if(!f)return;const v=document.createElement('video');v.playsInline=true;v.preload='auto';v.src=URL.createObjectURL(f);v.style.cssText='position:fixed;left:-9999px;width:200px';document.body.append(v);
 try{await new Promise((r,j)=>{v.onloadeddata=r;v.onerror=j;setTimeout(j,15000)});const z=Math.min(1,640/Math.max(v.videoWidth,v.videoHeight)),c=document.createElement('canvas');c.width=Math.round(v.videoWidth*z/2)*2;c.height=Math.round(v.videoHeight*z/2)*2;const g=c.getContext('2d');v.currentTime=Math.min(.5,(v.duration||1)/2);await new Promise(r=>{v.onseeked=r;setTimeout(r,2500)});g.drawImage(v,0,0,c.width,c.height);const mini=b64(new Uint8Array(await(await new Promise(r=>c.toBlob(r,'image/jpeg',.6))).arrayBuffer())),s=Math.min(60,Math.round(v.duration)||1);let o,mime=f.type||'video/mp4';
  if(f.size<6e6)o=new Uint8Array(await f.arrayBuffer());else{
   dire('Je prépare la vidéo, garde la page ouverte…');mime=['video/mp4;codecs=avc1.42E01E,mp4a.40.2','video/mp4','video/webm;codecs=vp8,opus','video/webm'].find(t=>window.MediaRecorder?.isTypeSupported(t));if(!mime||!c.captureStream)throw'lourd';
   const ac=new AudioContext(),sr=ac.createMediaElementSource(v),de=ac.createMediaStreamDestination();sr.connect(de);const fl=c.captureStream(24);de.stream.getAudioTracks().forEach(t=>fl.addTrack(t));const mr=new MediaRecorder(fl,{mimeType:mime,videoBitsPerSecond:1000000,audioBitsPerSecond:64000}),ps=[];mr.ondataavailable=x=>x.data.size&&ps.push(x.data);v.currentTime=0;await ac.resume();await v.play();mr.start(1000);
   await new Promise(r=>{const im=()=>{if(v.ended||v.currentTime>=60)return r();g.drawImage(v,0,0,c.width,c.height);dire(`Je prépare la vidéo : ${Math.round(100*v.currentTime/s)} %. Garde la page ouverte.`);requestAnimationFrame(im)};im()});await new Promise(r=>{mr.onstop=r;mr.stop()});v.pause();ac.close();dire('');o=new Uint8Array(await new Blob(ps).arrayBuffer())}
  await envoyer({t:'video',s,mime,mini},'Vidéo',o)}catch(x){dire('');alerte(x==='lourd'?'Cette vidéo est trop lourde pour ce téléphone. Envoie un extrait plus court.':'Cette vidéo ne passe pas. Essaie un extrait plus court.')}v.remove()};
// ---------- Vocal ----------
q('b-mic').onclick=async()=>{let fl;try{fl=await navigator.mediaDevices.getUserMedia({audio:true})}catch{return alerte('Autorise le micro pour envoyer un vocal.')}const mime=['audio/mp4','audio/webm;codecs=opus','audio/webm'].find(t=>window.MediaRecorder?.isTypeSupported(t))||'',mr=new MediaRecorder(fl,{...(mime?{mimeType:mime}:{}),audioBitsPerSecond:40000}),ps=[],t0=Date.now();let bon=false;mr.ondataavailable=e=>e.data.size&&ps.push(e.data);q('voix').hidden=false;
 const h=setInterval(()=>{const s=Math.round((Date.now()-t0)/1000);q('vt').textContent='🎙 '+s+' s';if(s>=60)q('vo').click()},250),fin=()=>{clearInterval(h);q('voix').hidden=true;if(mr.state!=='inactive')mr.stop();fl.getTracks().forEach(t=>t.stop())};
 mr.onstop=async()=>{if(!bon)return;const s=Math.max(1,Math.round((Date.now()-t0)/1000));envoyer({t:'vocal',s,mime:mr.mimeType||mime||'audio/mp4'},'Message vocal, '+s+' s',new Uint8Array(await new Blob(ps).arrayBuffer()))};mr.start();q('vn').onclick=fin;q('vo').onclick=()=>{bon=Date.now()-t0>700;fin()}};
// ---------- Le bouton + ----------
const IC={photo:['Photo','#94421c','<path d="M5 15h9l4-6h12l4 6h9v25H5zM24 19a8 8 0 1 0 .01 0z"/>'],video:['Vidéo','#5b2a86','<path d="M5 12h26v24H5zM31 21l12-7v20l-12-7z"/>'],sond:['Sondage','#8a5a0a','<path d="M8 40V24M20 40V10M32 40V18M44 40H4"/>'],rdv:['Rendez-vous','#8a2350','<path d="M6 10h36v32H6zM6 19h36M15 5v9M33 5v9"/>'],rire:['Autocollant','#9a3412','<circle cx="24" cy="24" r="19"/><path d="M13 20c1-3 5-3 6 0M29 20c1-3 5-3 6 0M13 28c5 8 17 8 22 0"/>'],doua:['Doua','#0a6354','<path d="M22 42V16c0-5-5-5-5 0v10l-6 7v9M26 42V16c0-5 5-5 5 0v10l6 7v9"/>'],doc:['Document','#2c4a5a','<path d="M11 4h18l9 9v31H11zM29 4v9h9M18 24h13M18 32h13"/>']};
q('b-plus').onclick=()=>{const f=feuille(`<h2>Envoyer à la famille</h2><div class="gr">${Object.entries(IC).map(([k,x])=>`<button data-k="${k}"><span style="--c:${x[1]}"><svg viewBox="0 0 48 48">${x[2]}</svg></span>${x[0]}</button>`).join('')}</div>`);f.querySelector('.gr').onclick=e=>{const k=e.target.closest('button')?.dataset.k;if(!k)return;f.hidden=true;if(k==='photo'||k==='video'||k==='doc')return q('f-'+k).click();({sond:sondage,rdv:rendezvous,rire:autocollant,doua:douas})[k]()}};
function autocollant(){const f=feuille(`<h2>Un autocollant</h2><div class="st">${['❤️','😂','🤲','🌙','👍','🎂','🌹','☕','🥰','🎉','🕌','🍰'].map(e=>`<button>${e}</button>`).join('')}</div>`);f.querySelector('.st').onclick=e=>{if(e.target.tagName!=='BUTTON')return;f.hidden=true;envoyer({t:'rire',x:e.target.textContent},e.target.textContent)}}
function douas(){const f=feuille(`<h2>Une doua</h2>${Object.entries(DOUAS).map(([k,d])=>`<button class="gros g2" data-d="${k}"><span class="ar" lang="ar">${d[0]}</span><br><small>${d[1]}</small></button>`).join('')}`);f.onclick=e=>{const k=e.target.closest('[data-d]')?.dataset.d;if(k)envoyer({t:'doua',x:k},'Doua');if(k||e.target===f)f.hidden=true}}
function sondage(){const f=feuille('<h2>Un sondage</h2><input id="s0" maxlength="200" placeholder="Ta question">'+[1,2,3,4].map(i=>`<input id="s${i}" maxlength="60" placeholder="Réponse ${i}${i>2?' (si besoin)':''}">`).join('')+'<button class="gros" id="sv">Envoyer</button>');q('sv').onclick=()=>{const x=q('s0').value.trim(),o=[1,2,3,4].map(i=>q('s'+i).value.trim()).filter(Boolean);if(!x||o.length<2)return;f.hidden=true;envoyer({t:'sond',x,o},x)}}
function rendezvous(){const f=feuille('<h2>Un rendez-vous de famille</h2><input id="r0" maxlength="200" placeholder="Par exemple : couscous chez Mané"><label>Jour<input type="date" id="r1"></label><label>Heure<input type="time" id="r2" value="12:30"></label><button class="gros" id="rv">Envoyer</button>');q('rv').onclick=()=>{const x=q('r0').value.trim(),d=q('r1').value,hh=q('r2').value;if(!x||!d||!hh)return;f.hidden=true;envoyer({t:'rdv',x,d,hh},x)}}
// ---------- Notifications ----------
async function abonnement(){try{const a=possible()&&Notification.permission==='granted'&&await sw.pushManager.getSubscription();if(a)poster({k:'s.push',d:JSON.stringify(a)})}catch{}}
function notifs(){q('notif').hidden=!(possible()&&Notification.permission==='default');abonnement()}
q('notif').onclick=async()=>{try{if(await Notification.requestPermission()==='granted'){await navigator.serviceWorker.ready;if(!await sw.pushManager.getSubscription())await sw.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:d64(VAPID.replace(/-/g,'+').replace(/_/g,'/')+'=')})}}catch(e){console.warn('notification '+e)}notifs()};
})();
