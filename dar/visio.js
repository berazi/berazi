// Appel vidéo entre la télé du Hadj ("tv") et le téléphone de Khalida ("tel"). Même fichier des deux côtés.
// Le fil chiffré (Pont.envoyer / recu) ne porte que la mise en relation ; l'image et le son vont directement d'un appareil à l'autre.
const $=i=>document.getElementById(i),R=Pont.role(),TV=R==='tv',NOM=TV?Pont.nom?.()||'Khalida':'',LUI=TV?NOM:'Le Hadj';
document.body.className=R;
let etat='repos',vu=false,s='',offre=null,pc=null,flux=null,face='user',minuteur=0,attente=0,coupure=0,rappel=0,encore=0,sonnerie=0,son=null,muet=false,parle=false;
const dire=(t,p='',boutons=[],vibre=false)=>{$('ecran').hidden=false;$('t').textContent=t;$('p').textContent=p;document.body.classList.toggle('vibre',vibre);const ph=TV&&Pont.photo?.();$('rond').textContent=ph?'':TV?NOM[0].toUpperCase():'H';$('rond').style.background=ph?`center/cover url(${ph})`:'';$('carte').hidden=true;
 $('b').innerHTML='';for(const[n,c,f]of boutons){const b=document.createElement('button');b.textContent=n;b.className=c;b.onclick=f;$('b').append(b)}$('b').firstChild?.focus()};
const envoyer=(k,d)=>Pont.envoyer(JSON.stringify({k,s,...(d?{d}:{})}));

// ---------- Sonnerie, composée ici ----------
function sonner(douce){taire();if(!TV&&!douce&&Pont.sonnerie)return Pont.sonnerie(true);try{son=son||new AudioContext();son.resume();const note=()=>{const t=son.currentTime+.05;(douce?[[440,0]]:[[659,0],[784,.2],[988,.4],[784,.6]]).forEach(([f,q])=>{const o=son.createOscillator(),g=son.createGain();o.frequency.value=f;g.gain.setValueAtTime(.0001,t+q);g.gain.exponentialRampToValueAtTime(douce?.08:.35,t+q+.03);g.gain.exponentialRampToValueAtTime(.0001,t+q+(douce?1:.35));o.connect(g).connect(son.destination);o.start(t+q);o.stop(t+q+(douce?1.05:.4))})};note();sonnerie=setInterval(note,douce?3000:2000)}catch{}}
function taire(){clearInterval(sonnerie);sonnerie=0;if(!TV)Pont.sonnerie?.(false)}

// ---------- Caméra et liaison ----------
async function camera(){
 const a={echoCancellation:true,noiseSuppression:true,autoGainControl:true},v=TV?{width:{ideal:960},height:{ideal:540},frameRate:{ideal:20,max:25}}:{width:{ideal:1280},height:{ideal:720},frameRate:{ideal:24,max:30},facingMode:face};
 for(const c of[{audio:a,video:v},{audio:a,video:true},{video:v},{audio:a}]){try{flux=await navigator.mediaDevices.getUserMedia(c);break}catch(e){console.warn('camera '+e.name)}}
 // Image sans son : on redemande le micro tout seul, sinon l'appel partirait muet sans prévenir.
 if(TV&&flux&&!flux.getAudioTracks().length)await nouveauMicro(0);
 if(TV)Pont.webcam?.(!!flux?.getVideoTracks().length);
 if(TV)verifierMicro(flux);
 const m=$('moi');if(flux?.getVideoTracks().length){m.srcObject=flux;m.hidden=false;m.className=face==='user'?'':'dos'}
}
// ---------- Micro de la télé ----------
const MICROS=[{echoCancellation:true,noiseSuppression:true,autoGainControl:true},true,{echoCancellation:true,noiseSuppression:false,autoGainControl:true}];
async function nouveauMicro(i){
 const f=flux;for(;f&&i<MICROS.length;i++)try{const n=(await navigator.mediaDevices.getUserMedia({audio:MICROS[i]})).getAudioTracks()[0];if(f!==flux){n.stop();return false}
  for(const t of f.getAudioTracks()){f.removeTrack(t);t.stop()}f.addTrack(n);await pc?.getSenders().find(x=>x.track?.kind==='audio')?.replaceTrack(n);console.log('micro '+i+' '+n.label);return true}catch(e){console.warn('micro '+e.name)}
 return false}
// Le niveau le plus fort entendu depuis la dernière lecture ; un micro en panne donne exactement zéro.
function oreille(f){try{const c=new AudioContext(),a=c.createAnalyser(),q=c.createMediaStreamSource(new MediaStream(f.getAudioTracks())),d=new Float32Array(a.fftSize=2048);q.connect(a);c.resume();return{lire(){a.getFloatTimeDomainData(d);let m=0;for(const x of d)m=Math.max(m,Math.abs(x));return m},marche:()=>c.state==='running',fin(){c.close()}}}catch{return null}}
let microMort=false;
async function verifierMicro(f){
 microMort=!f?.getAudioTracks().length;
 for(let i=1;f&&i<=MICROS.length;i++){if(f.getAudioTracks().length){const o=oreille(f);let m=0,n=0;for(;o&&n<30&&f===flux;n++){await new Promise(r=>setTimeout(r,120));m=Math.max(m,o.lire());if(m>0)break}const sur=o?.marche();o?.fin();if(f!==flux||!o||!sur)return;console.log('niveau '+m.toFixed(5));if(m>0){microMort=false;return}}
  microMort=true;if(i===MICROS.length||!await nouveauMicro(i))break}
 if(f&&f===flux&&etat==='enligne')alerteMicro()}
function alerteMicro(){const b=$('barre');b.innerHTML='<span>Le micro ne répond pas : on ne vous entend pas. Débranchez puis rebranchez la webcam. OK : raccrocher</span>';b.hidden=false}
// Essai depuis l'Assistance : on se voit et la barre suit la voix. Rien ne quitte la télé.
async function essai(){
 etat='essai';dire('Essai de la webcam et du micro','Un instant…',[['Fermer','oui',()=>{nettoyer();Pont.finir()}]]);await camera();if(etat!=='essai')return;
 try{console.log('appareils '+(await navigator.mediaDevices.enumerateDevices()).map(x=>x.kind+':'+x.label).join(' | '))}catch{}
 const c=$('carte');c.hidden=false;c.innerHTML='<p id="va"></p><div style="height:5vmin;width:80vmin;background:#0006;border-radius:3vmin;overflow:hidden"><i id="jauge" style="display:block;height:100%;width:0;background:#ffd27a"></i></div>';
 let o=null,pc0=0,quand=0,piste=null;
 const t=setInterval(()=>{if(etat!=='essai'){clearInterval(t);o?.fin();return}
  const p=flux?.getAudioTracks()[0];if(p&&p!==piste){o?.fin();piste=p;o=oreille(flux)}
  const m=o?o.lire():0;if(m>=pc0||Date.now()-quand>4000){pc0=m;quand=Date.now()}$('jauge').style.width=Math.min(100,Math.sqrt(m)*130)+'%';
  $('p').textContent=flux?.getVideoTracks().length?'L\'image marche. Parle normalement, assis à ta place.':'La webcam ne donne pas d\'image. Rebranche-la.';
  $('va').textContent=!p?'Aucun micro trouvé.':pc0>.06?'On t\'entend très bien.':pc0>.015?'On t\'entend un peu. Rapproche la webcam.':microMort?'Le micro ne répond pas. Rebranche la webcam.':'Je n\'entends rien pour l\'instant.'},100)}
function liaison(){
 pc=new RTCPeerConnection({iceServers:[{urls:['stun:stun.l.google.com:19302','stun:stun.cloudflare.com:3478']}],bundlePolicy:'max-bundle'});const mien=pc;
 pc.ontrack=e=>{const l=$('loin');if(l.srcObject!==e.streams[0])l.srcObject=e.streams[0]};
 pc.onconnectionstatechange=()=>{if(mien!==pc)return;const c=pc.connectionState;console.log('liaison '+c);clearTimeout(coupure);
  if(c==='connected')enLigne();else if(c==='failed')finir(parle?'L\'appel a été coupé.':'La connexion n\'a pas pu se faire.',true);else if(c==='disconnected')coupure=setTimeout(()=>finir('L\'appel a été coupé.',true),12000)};
 for(const k of['audio','video']){const t=flux?.getTracks().find(t=>t.kind===k);if(t)pc.addTrack(t,flux);else if(!offre)pc.addTransceiver(k,{direction:'recvonly'})}
}
// On attend les adresses de connexion avant d'envoyer : un seul message dans chaque sens.
const adresses=()=>new Promise(r=>{const p=pc;if(p.iceGatheringState==='complete')return r();const t=setTimeout(r,3000);p.onicegatheringstatechange=()=>{if(p.iceGatheringState==='complete'){clearTimeout(t);r()}}});
function debit(){for(const x of pc.getSenders())if(x.track?.kind==='video'){const p=x.getParameters();if(p.encodings?.[0]){p.encodings[0].maxBitrate=TV?900000:1500000;x.setParameters(p).catch(()=>{})}}}

// ---------- Déroulé ----------
async function appeler(){
 if(etat!=='repos')return;etat='appel';parle=false;vu=false;offre=null;s=Math.random().toString(36).slice(2)+Date.now().toString(36);const mien=s;Pont.occupe(true);
 dire(TV?`On appelle ${NOM}…`:'On appelle ton père…','Un instant…',[['Raccrocher','non',()=>raccrocher()]],true);
 await camera();if(s!==mien||etat!=='appel')return;liaison();await pc.setLocalDescription(await pc.createOffer());await adresses();if(s!==mien||etat!=='appel')return;
 envoyer('appel',pc.localDescription.sdp);sonner(true);$('p').textContent=TV?'On prévient son téléphone. Laissez-lui le temps de répondre.':'Connexion à la télé…';
 attente=setTimeout(()=>{if(etat==='appel'&&!TV&&$('p').textContent.startsWith('Connexion'))$('p').textContent='La télé ne répond pas. Elle est peut-être éteinte.'},9000);
 minuteur=setTimeout(()=>{if(etat!=='appel')return;envoyer('fin');if(TV)Pont.alerter('manque');finir(TV?NOM+' n\'a pas répondu.':'Le Hadj n\'a pas répondu.',true,TV?NOM+' vous rappellera, inch\'Allah.':vu?'Il verra ton appel manqué sur la télé.':'Sa télé est peut-être éteinte. Réessaie plus tard.')},60000);
 // Son appli sonne d'elle-même ; si elle ne répond pas vite, on passe par la notification.
 if(Pont.repeter?.())encore=setInterval(()=>{if(etat==='appel'&&!vu)envoyer('appel',pc.localDescription.sdp);else clearInterval(encore)},5000);
 if(TV)rappel=setTimeout(function insister(){if(etat!=='appel'||vu)return;Pont.alerter('appel');rappel=setTimeout(insister,18000)},4000);
}
function sonne(m){
 if(etat==='fin'||etat==='essai')nettoyer();
 if(etat==='appel'){if(TV)return;nettoyer()}else if(etat==='sonne'||etat==='liaison'||etat==='enligne'){if(m.s!==s)Pont.envoyer(JSON.stringify({k:'occupe',s:m.s}));return}
 etat='sonne';s=m.s;offre=m.d;Pont.occupe(true);envoyer('sonne');
 dire(LUI+(TV?' vous appelle':' t\'appelle'),TV?'Appuyez sur OK pour répondre.':'',[['Répondre','oui',repondre],['Pas maintenant','non',()=>raccrocher()]],true);sonner();
 minuteur=setTimeout(()=>{if(etat==='sonne')manque()},65000);
}
function manque(){Pont.manque();finir('Appel manqué',true,TV?NOM+' a essayé de vous appeler.':'')}
async function repondre(){
 if(etat!=='sonne')return;etat='liaison';clearTimeout(minuteur);taire();const mien=s;dire('Connexion…','',[['Raccrocher','non',()=>raccrocher()]],true);
 await camera();if(s!==mien||etat!=='liaison')return;
 try{liaison();await pc.setRemoteDescription({type:'offer',sdp:offre});await pc.setLocalDescription(await pc.createAnswer());await adresses();if(s!==mien||etat!=='liaison')return;envoyer('reponse',pc.localDescription.sdp);
  minuteur=setTimeout(()=>{if(etat==='liaison')finir('La connexion n\'a pas pu se faire.',true)},30000)}catch(e){console.warn('reponse '+e);envoyer('fin');finir('La connexion n\'a pas pu se faire.',true)}
}
function enLigne(){
 if(etat==='enligne')return;etat='enligne';parle=true;clearTimeout(minuteur);clearTimeout(attente);taire();debit();document.body.classList.remove('vibre');$('ecran').hidden=true;$('loin').hidden=false;$('loin').play().catch(()=>{});
 const b=$('barre');b.hidden=false;b.innerHTML='';
 if(TV&&!flux?.getVideoTracks().length){b.innerHTML='<span>La webcam est débranchée : on ne vous voit pas. Rebranchez-la, puis rappelez. OK : raccrocher</span>';return}
 if(TV&&microMort)return alerteMicro();
 if(TV){b.innerHTML='<span>OK : raccrocher ou continuer</span>';cacher(8000);return}
 for(const[n,c,f]of[['Raccrocher','non',()=>raccrocher()],['Micro','',e=>{muet=!muet;flux?.getAudioTracks().forEach(t=>t.enabled=!muet);e.target.textContent=muet?'Micro coupé':'Micro'}],['Tourner','',tourner]]){const x=document.createElement('button');x.textContent=n;x.className=c;x.onclick=f;b.append(x)}
}
// Sur la télé, pendant l'appel : OK ou une flèche montre les deux choix, sans la touche Retour.
let tCache=0;const cacher=n=>{clearTimeout(tCache);tCache=setTimeout(()=>{if(etat==='enligne'){$('barre').hidden=true;$('barre').innerHTML=''}},n)};
function choixAppel(){const b=$('barre');b.innerHTML='';b.hidden=false;for(const[n,c,f]of[['Continuer l\'appel','oui',()=>{b.hidden=true;b.innerHTML=''}],['Raccrocher','non',()=>raccrocher()]]){const x=document.createElement('button');x.textContent=n;x.className=c;x.onclick=f;b.append(x)}b.firstChild.focus();cacher(12000)}
async function tourner(){
 const v=flux?.getVideoTracks()[0];if(!v||!pc)return;face=face==='user'?'environment':'user';v.stop();
 try{const n=await navigator.mediaDevices.getUserMedia({video:{facingMode:face,width:{ideal:1280},height:{ideal:720}}}),t=n.getVideoTracks()[0];flux.removeTrack(v);flux.addTrack(t);await pc.getSenders().find(x=>x.track?.kind==='video'||x.track===v)?.replaceTrack(t);$('moi').srcObject=flux;$('moi').className=face==='user'?'':'dos'}catch(e){console.warn('tourner '+e)}
}
function raccrocher(){if(etat==='repos'||etat==='fin')return TV?Pont.finir():accueil();envoyer(etat==='sonne'?'refus':'fin');finir('Appel terminé',false)}
function nettoyer(){clearTimeout(rappel);clearInterval(encore);clearTimeout(minuteur);clearTimeout(attente);clearTimeout(coupure);taire();const p=pc;pc=null;p?.close();flux?.getTracks().forEach(t=>t.stop());flux=null;offre=null;muet=false;for(const i of['loin','moi']){$(i).srcObject=null;$(i).hidden=true}$('barre').hidden=true}
function finir(t,long,p=''){nettoyer();etat='fin';dire(t,p,TV?[['Fermer','',()=>Pont.finir()]]:[['OK','oui',accueil]]);if(!TV)Pont.occupe(false);const x=s;setTimeout(()=>{if(etat==='fin'&&s===x)TV?Pont.finir():accueil()},long?9000:2500)}
function accueil(){etat='repos';Pont.occupe(false);dire('Appeler le Hadj','Sa télé sonne, il répond avec la télécommande.',[['Appeler','oui',appeler]]);
 const q=Pont.manqueQuoi?.();if(q){const[x,n]=Pont.carte?.(q)||{relier:['Dernière étape : rouvre le lien reçu sur WhatsApp et touche « Relier l\'appli ».','Ouvrir la page'],autoriser:['Pour qu\'il te voie et t\'entende, autorise la caméra et le micro.','Autoriser'],installer:['Par sécurité, si l\'appli s\'endort : installe l\'appli gratuite ntfy, puis reviens ici.','Installer ntfy'],abonner:['Dernière étape, pour ne manquer aucun appel.','Recevoir ses appels'],dessus:['Pour que l\'appel s\'ouvre tout seul : trouve « Appeler le Hadj » et active-le.','Ouvrir tout seul'],batterie:['Laisse l\'appli écouter quand l\'écran est éteint.','Autoriser']}[q];$('carte').hidden=false;$('carte').innerHTML=`<p>${x}</p><button>${n}</button>`;$('carte').querySelector('button').onclick=()=>Pont.preparer(q)}}
window.revenir=()=>{if(etat==='repos'&&!TV)accueil()};

window.recu=j=>{const m=typeof j==='string'?JSON.parse(j):j;
 if(m.k==='salut'){if(etat==='appel'&&pc?.localDescription&&!vu)envoyer('appel',pc.localDescription.sdp);return}
 if(m.k==='appel'&&s&&m.s===s)return;console.log('recu '+m.k+' '+etat);
 if(m.k==='appel')return sonne(m);if(m.s!==s)return;
 if(m.k==='sonne'&&etat==='appel'){vu=true;clearTimeout(attente);$('p').textContent=TV?'Ça sonne…':'Ça sonne chez lui…'}
 else if(m.k==='reponse'&&etat==='appel'&&pc){etat='liaison';clearTimeout(minuteur);taire();$('p').textContent='Connexion…';pc.setRemoteDescription({type:'answer',sdp:m.d}).catch(e=>console.warn('sdp '+e));minuteur=setTimeout(()=>{if(etat==='liaison'){envoyer('fin');finir('La connexion n\'a pas pu se faire.',true)}},30000)}
 else if(m.k==='refus')finir(TV?NOM+' ne peut pas répondre.':'Le Hadj ne peut pas répondre.',true);
 else if(m.k==='occupe')finir('Déjà en ligne',true,'Réessaie dans un moment.');
 else if(m.k==='fin'){if(etat==='sonne')manque();else if(etat!=='fin'&&etat!=='repos')finir('Appel terminé',true)}};
window.retour=()=>{if(etat==='essai')nettoyer();if(etat==='repos'||etat==='essai')Pont.finir();else raccrocher()};
addEventListener('keydown',e=>{if(TV&&etat==='enligne'&&!$('barre').querySelector('button')&&/^(Arrow|Enter)/.test(e.key)){e.preventDefault();return choixAppel()}if(!TV||!/^Arrow/.test(e.key))return;e.preventDefault();const l=[...document.querySelectorAll('button')].filter(b=>b.offsetParent),i=l.indexOf(document.activeElement),n=/Right|Down/.test(e.key)?1:-1;l[Math.max(0,Math.min(l.length-1,i+n))]?.focus()});
const depart=Pont.depart();
if(depart==='essai')essai();else if(depart==='appeler')appeler();else if(depart)recu(depart);else if(!TV){accueil();Pont.envoyer(JSON.stringify({k:'salut'}))} // la télé sait que ce téléphone est prêt
