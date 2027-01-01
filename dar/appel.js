// La page d'appel (iPhone, et Android sans installer). Elle ne contient aucune clé : tout vient du lien personnel.
// Les relais ne voient que du texte chiffré ; l'image et le son vont directement du téléphone à la télé.
(async()=>{
const VAPID='BFxIvsf3nxOYHOL4REa8rYlmthmjURJi0rV_WEJ7lAUxiNYV9tu1pwBxf6zqlj4Blv9jzGPgqiPvoYysXKXmUwg',RELAIS=window.RELAIS_ESSAI||['wss://broker.emqx.io:8084/mqtt','wss://broker.hivemq.com:8884/mqtt'];
const q=i=>document.getElementById(i),T=new TextEncoder(),D=new TextDecoder();
const iOS=/iPhone|iPad|iPod/.test(navigator.userAgent)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1),android=/Android/.test(navigator.userAgent);
const installee=matchMedia('(display-mode: standalone)').matches||navigator.standalone===true;
const lire=k=>{try{return localStorage.getItem(k)||''}catch{return''}},garder=(k,v)=>{try{localStorage.setItem(k,v)}catch{}};
const depot=/^#([0-9a-f]{32})\.Photos(?:\.([^#]*))?$/.exec(location.hash);// lien « boîte à photos » : il ne remplace jamais le lien personnel
const valable=t=>/([0-9a-f]{32})(?:\.([^#\s]*))?/.exec(t||'');

// ---------- Le lien personnel ----------
// Sur iPhone, l'appli posée sur l'écran d'accueil a sa propre mémoire : on garde le lien à plusieurs endroits.
async function lien(){
 let v=valable(location.hash)||valable(lire('jeton'))||valable((document.cookie.match(/(?:^|; )dar=([^;]*)/)||[])[1]&&decodeURIComponent(document.cookie.match(/(?:^|; )dar=([^;]*)/)[1]));
 if(!v)try{const r=await(await caches.open('dar')).match('jeton');if(r)v=valable(await r.text())}catch{}
 return v}
async function retenir(t){garder('jeton',t);document.cookie='dar='+encodeURIComponent(t)+';max-age=31536000;path='+location.pathname+';secure;samesite=strict';try{await(await caches.open('dar')).put('jeton',new Response(t))}catch{}
 if(location.hash.slice(1)!==t)history.replaceState(null,'','#'+t)}
const montrer=h=>{q('ecran').hidden=true;q('pose').hidden=false;q('pose').innerHTML='<div><img class="ic" src="icone-180.png" alt="">'+h+'</div>'};
function demander(){montrer('<h1>Appeler Hadj</h1><p>Colle ici le lien personnel reçu sur WhatsApp.</p><input id="colle" autocapitalize="off" autocorrect="off" placeholder="https://…"><button id="va">Continuer</button>');
 q('va').onclick=()=>{const v=valable(q('colle').value);if(v){location.hash=v[0];location.reload()}else q('colle').value=''}}
if(/\.Photos/.test(lire('jeton'))){try{localStorage.removeItem('jeton')}catch{}document.cookie='dar=;max-age=0;path='+location.pathname;try{await(await caches.open('dar')).delete('jeton')}catch{}}// laissé par l'ancienne page
const v=depot||await lien();if(!v)return demander();
if(!depot)await retenir(v[0]);const jeton=v[1];let prenom='';try{prenom=decodeURIComponent(v[2]||'').replace(/[^\p{L} -]/gu,'').slice(0,14)}catch{}

// ---------- Installation ----------
const partage='<svg viewBox="0 0 24 24" fill="none" stroke="#ffd27a" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 15V3M8 7l4-4 4 4M7 11H5v10h14V11h-2"/></svg>';
if(!depot&&!installee&&!sessionStorage.getItem('sans')&&(iOS||android)){
 const salam='<h1>Salam'+(prenom?' '+prenom:'')+' !</h1>';
 await new Promise(suite=>{
  if(iOS)montrer(salam+'<p>Pose l\'appli sur ton iPhone, pour appeler Hadj et recevoir ses appels.</p><ol><li>Dans <b>Safari</b>, touche Partager '+partage+' (parfois caché derrière les trois points).</li><li>Descends et touche <b>Sur l\'écran d\'accueil</b>, puis <b>Ajouter</b>.</li><li>Ouvre la nouvelle icône <b>Hadj</b> et suis le bouton jaune.</li></ol><button class="vide" id="sans">Appeler sans installer</button>');
  else montrer(salam+'<p>Installe l\'appli pour que ton téléphone sonne quand Hadj t\'appelle.</p><ol><li><b>Télécharge</b> l\'appli, puis ouvre le fichier et installe-le. Le téléphone prévient qu\'il ne vient pas du Play Store, c\'est normal.</li><li>Reviens sur cette page et touche <b>Relier l\'appli</b>.</li></ol><a href="appeler-le-hadj.apk" download>1. Télécharger l\'appli</a><a href="intent://relier/'+jeton+'#Intent;scheme=darmansour;package=fr.darmansour.khalida;end">2. Relier l\'appli</a><button class="vide" id="sans">Appeler sans installer</button>');
  q('sans').onclick=()=>{sessionStorage.setItem('sans','1');suite()}});
}
q('pose').hidden=true;q('ecran').hidden=false;
if(!window.RTCPeerConnection||!window.CompressionStream||!crypto.subtle)return montrer('<h1>Téléphone trop ancien</h1><p>Mets à jour ton téléphone (iOS 16.4 au minimum), puis rouvre ce lien.</p>');

// ---------- Chiffrement, le même que sur la télé ----------
const hache=async t=>new Uint8Array(await crypto.subtle.digest('SHA-256',T.encode(t+':'+jeton))),hexa=(b,n)=>[...b.slice(0,n)].map(x=>x.toString(16).padStart(2,'0')).join('');
const CANAL='dar/dar-v-'+hexa(await hache('visio'),14),CLE=await crypto.subtle.importKey('raw',await hache('cle'),'AES-GCM',false,['encrypt','decrypt']);
const passer=async(b,f)=>new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(f)).arrayBuffer());
const b64=b=>{let s='';for(let i=0;i<b.length;i+=8192)s+=String.fromCharCode(...b.subarray(i,i+8192));return btoa(s)},d64=t=>Uint8Array.from(atob(t),c=>c.charCodeAt(0));
async function chiffrer(o){const iv=crypto.getRandomValues(new Uint8Array(12)),x=new Uint8Array(await crypto.subtle.encrypt({name:'AES-GCM',iv},CLE,await passer(T.encode(JSON.stringify(o)),new CompressionStream('deflate-raw')))),r=new Uint8Array(12+x.length);r.set(iv);r.set(x,12);return b64(r)}
async function dechiffrer(t){try{const a=d64(t);return JSON.parse(D.decode(await passer(new Uint8Array(await crypto.subtle.decrypt({name:'AES-GCM',iv:a.slice(0,12)},CLE,a.slice(12))),new DecompressionStream('deflate-raw'))))}catch{return null}}

// ---------- Les deux relais ----------
const vus=[],file=[];
async function arrive(t){if(vus.includes(t))return;vus.push(t);if(vus.length>60)vus.shift();const m=await dechiffrer(t);if(!m||m.q!=='tv'||Math.abs(Date.now()-m.h)>180000)return;if(m.k==='aide'&&!depot)return aide(m);window.recu?.(m)}
// « Qui emmène Mané ? » : la demande de la télé, et deux réponses. On répète jusqu'à ce que la télé confirme.
let aideId='',aideRep=0;
function aide(m){
 if(m.fini){if(m.id===aideId)fermerAide();return}
 if(etat!=='repos')return;const net=t=>String(t||'').replace(/[<>&"]/g,''),moi=m.av&&prenom&&m.av===prenom;
 if(m.id!==aideId&&(m.av||m.non))return;clearInterval(aideRep);aideId=m.id;
 const bas=m.av?`<p><b>${moi?'C\'est noté, merci ! La télé affiche ton nom.':net(m.av)+' s\'en occupe déjà.'}</b></p><button id="af">Fermer</button>`:m.non?'<p><b>C\'est noté. La famille cherche quelqu\'un d\'autre.</b></p><button id="af">Fermer</button>':`<button id="ao">Je l'emmène</button><button id="an" class="vide">Je ne peux pas</button>`;
 montrer(`<h1>${net(m.t)}</h1><p>${net(m.m)}</p>${bas}`);
 if(q('af'))return void(q('af').onclick=fermerAide);
 const dire=oui=>{const b=[q('ao'),q('an')];b.forEach(x=>x.disabled=true);(oui?b[0]:b[1]).textContent='Envoi…';let n=0;const va=()=>{if(++n>6){clearInterval(aideRep);b.forEach(x=>x.disabled=false);b[0].textContent='Réessayer : je l\'emmène';b[1].textContent='Je ne peux pas';return}poster({k:'jeviens',id:m.id,oui})};va();aideRep=setInterval(va,4000)};
 q('ao').onclick=()=>dire(true);q('an').onclick=()=>dire(false)}
function fermerAide(){clearInterval(aideRep);aideId='';q('pose').hidden=true;q('ecran').hidden=false}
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
let derniere=0;
async function poster(o){const t=await chiffrer({...o,q:'tel',h:Date.now()});let ok=false;for(const r of relais)ok=r.envoyer(t)||ok;if(!ok&&o.k!=='salut'){file.push([Date.now(),t]);if(file.length>10)file.shift()}}
function pretes(){for(const[h,t]of file.splice(0))if(Date.now()-h<20000)relais.forEach(r=>r.envoyer(t));poster({k:'salut'});if(!depot&&Date.now()-derniere>6e4){derniere=Date.now();abonnement()}}
var etat='repos';const relais=RELAIS.map(u=>new Relais(u));
document.addEventListener('visibilitychange',()=>{if(document.visibilityState!=='visible')return;for(const r of relais)if(r.w.readyState>1){r.essais=0;r.ouvrir()}else if(r.pret)poster({k:'salut'});window.revenir?.()});

if(depot)return photos();
// ---------- Notifications ----------
const sw=await navigator.serviceWorker?.register('sw.js').catch(()=>null);
const possible=()=>!!(sw?.pushManager&&window.Notification);
async function abonnement(){try{const a=possible()&&Notification.permission==='granted'&&await sw.pushManager.getSubscription();if(a)poster({k:'push',d:JSON.stringify(a)})}catch{}}
async function abonner(){try{if(await Notification.requestPermission()!=='granted')return revenir();await navigator.serviceWorker.ready;const c=d64(VAPID.replace(/-/g,'+').replace(/_/g,'/')+'=');
  if(!await sw.pushManager.getSubscription())await sw.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:c});await abonnement()}catch(e){console.warn('notification '+e)}revenir()}

window.Pont={role:()=>'tel',depart:()=>'',envoyer:j=>poster(JSON.parse(j)),occupe:x=>{etat=x?'appel':'repos'},alerter(){},manque(){},repeter:()=>true,finir(){revenir()},
 manqueQuoi:()=>possible()&&Notification.permission==='default'?'notif':possible()&&Notification.permission==='denied'?'refus':'',
 carte:q=>({notif:['Pour être prévenu quand Hadj t\'appelle.','Recevoir ses appels'],refus:['Les notifications sont coupées. Va dans Réglages > Notifications > Hadj pour les autoriser.','D\'accord']})[q],
 preparer:q=>{if(q==='notif')abonner()}};
const s=document.createElement('script');s.src='visio.js?v=10';document.body.append(s);

// ---------- Boîte à photos ----------
// Chacun a son lien et son code. La box vérifie le code ; il n'est écrit nulle part dans cette page.
function photos(){
 let nom='';let porte=false;try{const d=decodeURIComponent(depot[2]||'');porte=d.endsWith('~porte');nom=d.replace('~porte','').slice(0,14)}catch{}
 const sur=nom.replace(/[<>&"]/g,''),tel=hexa(crypto.getRandomValues(new Uint8Array(6)),6),cle='photos:'+nom;
 document.title=porte?'Ma photo sur ma porte':'Photos pour la télé';
 if(!nom)return montrer('<h1>Photos pour la télé</h1><p>Ce lien a changé. Sur la télé, ouvre « Nos photos », choisis ta porte et scanne le nouveau carré.</p>');
 montrer(`<h1>Salam ${sur} !</h1><p id="pe">Connexion à la télé…</p><div id="pc" hidden><input id="pn" type="text" inputmode="numeric" autocomplete="off" maxlength="4" placeholder="••••" aria-label="Code à 4 chiffres" style="text-align:center;font-size:34px;letter-spacing:14px;-webkit-text-security:disc"><button id="pv">Valider</button></div><div id="px" hidden><div id="cad"><canvas id="cr" width="600" height="600" hidden></canvas><div id="cz" hidden><input id="zo" type="range" min="1" max="4" step="0.01" value="1" aria-label="Agrandir"><p>Glisse la photo pour centrer ton visage.</p><button id="cm">Mettre sur ma porte</button></div><input type="file" id="cf" accept="image/*" hidden><button id="cb">Choisir ma photo pour ma porte</button></div><div id="pxx"><input type="file" id="pf" accept="image/*" multiple hidden><button id="pb">Choisir des photos</button><button id="ps" class="vide">Envoyer ce lien à ${sur}</button><h2 id="gt" hidden></h2><div id="gal" class="gal"></div></div></div><div id="grand" hidden></div><p style="margin-top:22px;font-size:15px">Les photos sont chiffrées pendant l'envoi et gardées seulement dans la box.</p>`);
 const e=q('pe'),f=q('pf'),att={};let la=0,occupe=false,code=lire(cle),etat='',essai='';
 const hash=async c=>hexa(new Uint8Array(await crypto.subtle.digest('SHA-256',T.encode('photos:'+nom+':'+c))),32);
 const ecrire=(o)=>poster({...o,de:nom,c:tel,code});
 function voir(x){if(x===etat&&x!=='faux')return;etat=x;q('pc').hidden=!['nouveau','code','faux','attente'].includes(x);q('px').hidden=x!=='ok';
  e.textContent={ok:porte?'La télé est prête. Choisis une photo où on voit bien ton visage.':'La télé est prête.',nouveau:'Choisis un code à 4 chiffres. Il protège tes photos : garde-le pour toi.',code:'Tape ton code à 4 chiffres.',faux:'Ce n\'est pas le bon code. Oublié ? Miloud peut le remettre à zéro.',attente:'Trop d\'essais. Attends une minute.',inconnu:'Cette porte n\'existe plus sur la télé.',absent:'La télé ne répond pas. Elle est peut-être éteinte. Garde cette page ouverte.'}[x];
  if(!q('pc').hidden)q('pn').value=''}
 window.recu=m=>{const g=rep[m.k==='vue'?m.f+m.mini+m.i:m.k==='ote'?'ote'+m.f:m.k];if(g&&m.c===tel){la=Date.now();return g(m)}if(m.k==='recu'&&att[m.p]){la=Date.now();return att[m.p](m)}if(m.k!=='la'||m.c!==tel)return;la=Date.now();
  if(m.droit==='ok'){if(code)garder(cle,code);voir('ok');if(!galerie&&!porte)lister()}else if(m.droit==='faux'){code='';garder(cle,'');voir(essai?'faux':'code');essai=''}else if(!occupe&&!(etat==='faux'&&m.droit==='code'))voir(m.droit)};
 let galerie=null;const rep={};// la galerie : la box garde les photos, le téléphone ne fait que les regarder
 const demander=(cle,o,ms=7000)=>new Promise(async r=>{for(let t=0;t<3;t++){const m=await new Promise(f=>{const h=setTimeout(()=>f(null),ms);rep[cle]=x=>{clearTimeout(h);f(x)};ecrire(o)});if(m){delete rep[cle];return r(m)}}delete rep[cle];r(null)});
 async function image(f,mini){const l=[];for(let i=0,n=1;i<n;i++){const m=await demander(f+mini+i,{k:'voir',f,mini,i});if(!m)return'';n=m.n;l.push(d64(m.d))}return URL.createObjectURL(new Blob(l,{type:'image/jpeg'}))}
 const petites={};let tour=Promise.resolve();
 const oeil=new IntersectionObserver(l=>l.forEach(x=>{if(!x.isIntersecting)return;oeil.unobserve(x.target);const b=x.target,f=b.dataset.f;tour=tour.then(async()=>{if(!b.isConnected)return;const u=petites[f]||=await image(f,true);if(u)b.style.backgroundImage=`url(${u})`;else delete petites[f]})}),{rootMargin:'150px'});
 async function lister(){galerie||=[];const m=await demander('liste',{k:'liste'});if(!m){galerie=null;return}galerie=m.l;dessiner()}
 function dessiner(){const g=q('gal');g.textContent='';q('gt').hidden=!galerie.length;q('gt').textContent=galerie.length>1?`Les ${galerie.length} photos de la télé`:'La photo de la télé';
  for(const[f,de]of galerie){const b=document.createElement('button');b.dataset.f=f;b.setAttribute('aria-label',de?'Photo envoyée par '+de:'Photo');if(de){const i=document.createElement('i');i.textContent=de;b.append(i)}if(petites[f])b.style.backgroundImage=`url(${petites[f]})`;else oeil.observe(b);b.onclick=()=>grande(f,de);g.append(b)}}
 async function grande(f,de){const z=q('grand'),mienne=de===nom||nom==='Miloud';z.hidden=false;z.innerHTML='<img alt=""><p></p><button id="gx" hidden></button><button id="gf" class="vide">Fermer</button>';const p=z.querySelector('p'),im=z.querySelector('img'),x=q('gx');let sur2=false;im.src=petites[f]||'icone-180.png';p.textContent='Chargement…';z.dataset.f=f;
  const fermer=()=>{z.hidden=true;z.dataset.f='';z.innerHTML=''};q('gf').onclick=fermer;x.hidden=!mienne;x.textContent='Supprimer de la télé';
  x.onclick=async()=>{if(!sur2){sur2=true;x.textContent='Oui, supprimer pour toujours';q('gf').textContent='Non, la garder';return}x.disabled=true;p.textContent='Suppression…';const m=await demander('ote'+f,{k:'oter',f});if(z.dataset.f!==f)return;if(m?.ok){galerie=galerie.filter(a=>a[0]!==f);dessiner();fermer();e.textContent='La photo est supprimée.'}else{x.disabled=false;p.textContent='La télé n\'a pas confirmé. Réessaie.'}};
  const u=await image(f,false);if(z.dataset.f!==f)return;if(u){im.src=u;im.onload=()=>URL.revokeObjectURL(u)}p.textContent=u?(de?'Envoyée par '+de:''):'La photo n\'est pas arrivée. Réessaie.'}
 const salut=()=>{if(occupe)return;ecrire({k:'bonjour'});if(Date.now()-la>16000)voir('absent')};
 la=Date.now();setTimeout(salut,1200);setInterval(salut,5000);
 q('pv').onclick=async()=>{const c=q('pn').value.trim();if(!/^\d{4}$/.test(c)){e.textContent='Il faut 4 chiffres.';return}essai=c;const neuf=etat==='nouveau';code=await hash(c);e.textContent='Vérification…';ecrire({k:neuf?'choisir':'bonjour'})};
 q('pn').onkeydown=x=>{if(x.key==='Enter')q('pv').click()};
 q('pb').onclick=()=>f.click();
 // Ma photo sur ma porte : on la centre dans le rond, puis elle part comme les autres.
 if(porte)q('pxx').hidden=true;else q('cb').className='vide';
 const cr=q('cr'),g2=cr.getContext('2d');let im=null,zx=0,zy=0;
 const poser=()=>{const z=Math.max(600/im.width,600/im.height)*q('zo').value,w=im.width*z,h=im.height*z;zx=Math.min(0,Math.max(600-w,zx));zy=Math.min(0,Math.max(600-h,zy));g2.drawImage(im,zx,zy,w,h)};
 q('cb').onclick=()=>q('cf').click();
 q('cf').onchange=async()=>{const x=q('cf').files[0];q('cf').value='';if(!x)return;try{im=await createImageBitmap(x)}catch{e.textContent='Cette photo ne s\'ouvre pas. Choisis-en une autre.';return}
  q('zo').value=av=1;const z=Math.max(600/im.width,600/im.height);zx=(600-im.width*z)/2;zy=im.height>im.width?(600-im.height*z)/3:0;cr.hidden=q('cz').hidden=false;q('cb').textContent='Choisir une autre photo';q('cb').className='vide';poser()};
 let av=1;q('zo').oninput=()=>{const k=q('zo').value/av;zx=300-(300-zx)*k;zy=300-(300-zy)*k;av=+q('zo').value;poser()};
 let pt=null;cr.onpointerdown=x=>{pt=[x.clientX,x.clientY];cr.setPointerCapture(x.pointerId)};cr.onpointermove=x=>{if(!pt)return;const k=600/cr.clientWidth;zx+=(x.clientX-pt[0])*k;zy+=(x.clientY-pt[1])*k;pt=[x.clientX,x.clientY];poser()};cr.onpointerup=cr.onpointercancel=()=>{pt=null};
 q('cm').onclick=async()=>{occupe=true;q('cm').disabled=true;try{const o=new Uint8Array(await(await new Promise(r=>cr.toBlob(r,'image/jpeg',.88))).arrayBuffer());await envoyer(o,c=>{e.textContent='Envoi : '+c+' %'},{porte:true});cr.hidden=q('cz').hidden=true;q('cb').textContent='Changer ma photo';e.textContent='C\'est fait ! Ta photo est sur ta porte.'}catch{e.textContent='La photo n\'est pas passée. Réessaie.'}occupe=false;q('cm').disabled=false;la=Date.now()};
 q('ps').onclick=async()=>{const t=`Salam ${nom} ! Ouvre ce lien pour envoyer tes photos sur la télé de Hadj. Il est personnel : ${location.href}`;try{if(navigator.share)await navigator.share({text:t});else location.href='https://wa.me/?text='+encodeURIComponent(t)}catch{}};
 const reduire=async x=>{const i=await createImageBitmap(x),z=Math.min(1,1920/Math.max(i.width,i.height)),c=document.createElement('canvas');c.width=Math.round(i.width*z);c.height=Math.round(i.height*z);c.getContext('2d').drawImage(i,0,0,c.width,c.height);return new Uint8Array(await(await new Promise(r=>c.toBlob(r,'image/jpeg',.82))).arrayBuffer())};
 async function envoyer(x,dit,plus){const o=plus?x:await reduire(x),T0=60000,n=Math.ceil(o.length/T0),p=hexa(crypto.getRandomValues(new Uint8Array(8)),8);let fin=null;
  for(let i=0;i<n;i++){let ok=null;for(let t=0;t<4&&!ok;t++)ok=await new Promise(r=>{const h=setTimeout(()=>r(null),8000);att[p]=m=>{if(m.i===i){clearTimeout(h);r(m)}};ecrire({k:'photo',...plus,p,i,n,d:b64(o.subarray(i*T0,(i+1)*T0))})});
   if(!ok){delete att[p];throw 0}fin=ok;dit(Math.round(100*(i+1)/n))}
  delete att[p];if(!fin.ok)throw 1}
 f.onchange=async()=>{const l=[...f.files];f.value='';if(!l.length)return;occupe=true;q('pb').disabled=true;let ok=0,non=0;
  for(const[i,x]of l.entries()){try{await envoyer(x,c=>{e.textContent=`Photo ${i+1} sur ${l.length} : ${c} %`});ok++}catch{non++}}
  occupe=false;q('pb').disabled=false;if(ok)lister();la=Date.now();e.textContent=(ok?ok+(ok>1?' photos sont sur la télé. ':' photo est sur la télé. '):'')+(non?non+(non>1?' photos ne sont pas passées.':' photo n\'est pas passée.')+' Réessaie.':'')};
}
})();
