// Fichier généré depuis Scripts/PleinCadre.js — modifier le .js puis régénérer.
import Foundation

enum BrowserScript {
    static let source = #"""
/* PleinCadre : lecteur flottant "plein cadre" pour les vidéos en direct.
 * Affiche l'image COMPLÈTE de la vidéo (non recadrée) dans une fenêtre déplaçable et redimensionnable,
 * sans dépendre du Picture-in-Picture d'iOS. 100 % local : aucune donnée n'est envoyée nulle part. */
(function () {
  'use strict';
  if (window.__pleinCadre) return;
  window.__pleinCadre = true;

  var Z = '2147483647';
  var S = {
    viewer: null, vid: null, canvas: null, ctx: null, src: null, mode: '',
    rvfc: 0, raf: 0, check: 0, timer: 0, pipVideo: null,
    ratio: 16 / 9, width: 0, prevWidth: 0, fitted: false, launcher: null
  };

  function css(el, o) { for (var k in o) { el.style[k] = o[k]; } return el; }
  function mk(tag, o) { var e = document.createElement(tag); if (o) { css(e, o); } return e; }

  /* ---------- recherche de la vidéo principale ---------- */
  function collectVideos(root, out) {
    var list = root.querySelectorAll('video'), i;
    for (i = 0; i < list.length; i++) { out.push(list[i]); }
    var all = root.querySelectorAll('*');
    for (i = 0; i < all.length; i++) {
      var sr = all[i].shadowRoot;
      if (sr) { collectVideos(sr, out); }
    }
    return out;
  }
  /* Ma propre caméra virtuelle (source cachée + aperçu de soi) n'est jamais proposée. */
  function isVirtualCam(v) {
    try {
      if (v.hasAttribute && v.hasAttribute('data-vcam')) { return true; }
      var raw = document.documentElement.getAttribute('data-vcam-ids') || '';
      if (!raw) { return false; }
      var list = raw.split(','), s = v.srcObject;
      if (s) {
        if (s.id && list.indexOf(s.id) >= 0) { return true; }
        var tr = s.getTracks ? s.getTracks() : [];
        for (var i = 0; i < tr.length; i++) { if (list.indexOf(tr[i].id) >= 0) { return true; } }
      }
    } catch (e) {}
    return false;
  }
  function usable(v) {
    return !v.__pcClone && v.videoWidth >= 160 && v.videoHeight >= 90 && v.readyState >= 2 && !isVirtualCam(v);
  }
  /* Surface réellement visible à l'écran : la vidéo de l'interlocuteur est en général la plus grande. */
  function onScreenArea(v) {
    var r = v.getBoundingClientRect();
    var w = Math.max(0, Math.min(r.right, window.innerWidth) - Math.max(r.left, 0));
    var h = Math.max(0, Math.min(r.bottom, window.innerHeight) - Math.max(r.top, 0));
    return w * h;
  }
  function score(v) { return onScreenArea(v) * (v.paused ? 0.5 : 1) + (v.videoWidth * v.videoHeight) / 1000; }
  function candidates() {
    return collectVideos(document, []).filter(usable).sort(function (a, b) { return score(b) - score(a); });
  }
  function pickVideo() {
    var c = candidates();
    return c.length ? c[0] : null;
  }

  /* ---------- petit message ---------- */
  function toast(msg) {
    if (!S.viewer) { return; }
    var t = mk('div', {
      position: 'absolute', left: '8px', right: '8px', bottom: '8px', padding: '6px 10px',
      background: 'rgba(0,0,0,.75)', color: '#fff', font: '13px -apple-system, sans-serif',
      borderRadius: '8px', textAlign: 'center', pointerEvents: 'none'
    });
    t.textContent = msg;
    S.viewer.appendChild(t);
    setTimeout(function () { if (t.parentNode) { t.parentNode.removeChild(t); } }, 2600);
  }

  /* ---------- taille / position ---------- */
  function clamp() {
    if (!S.viewer) { return; }
    var r = S.viewer.getBoundingClientRect();
    var l = Math.min(Math.max(r.left, 40 - r.width), window.innerWidth - 40);
    var t = Math.min(Math.max(r.top, 0), window.innerHeight - 40);
    S.viewer.style.left = l + 'px';
    S.viewer.style.top = t + 'px';
  }
  function applySize() {
    if (!S.viewer) { return; }
    var maxW = window.innerWidth - 8, maxH = window.innerHeight - 8;
    var w = Math.max(120, Math.min(S.width, maxW));
    var h = w / S.ratio;
    if (h > maxH) { h = maxH; w = h * S.ratio; }
    S.width = w;
    css(S.viewer, { width: w + 'px', height: h + 'px' });
    clamp();
  }

  /* ---------- source d'image : flux direct ou miroir (canvas) ---------- */
  function detachMedia() {
    clearTimeout(S.check);
    if (S.rvfc && S.src && S.src.cancelVideoFrameCallback) { try { S.src.cancelVideoFrameCallback(S.rvfc); } catch (e) {} }
    if (S.raf) { cancelAnimationFrame(S.raf); }
    S.rvfc = 0; S.raf = 0;
    if (S.vid) { try { S.vid.srcObject = null; } catch (e) {} if (S.vid.parentNode) { S.vid.parentNode.removeChild(S.vid); } }
    if (S.canvas && S.canvas.parentNode) { S.canvas.parentNode.removeChild(S.canvas); }
    if (S.pipVideo) {
      try { S.pipVideo.srcObject = null; } catch (e) {}
      if (S.pipVideo.parentNode) { S.pipVideo.parentNode.removeChild(S.pipVideo); }
    }
    S.vid = null; S.canvas = null; S.ctx = null; S.pipVideo = null; S.mode = '';
  }

  function drawLoop() {
    var v = S.src, c = S.canvas;
    if (!v || !c || !S.ctx) { return; }
    if (v.videoWidth && c.width !== v.videoWidth) { c.width = v.videoWidth; c.height = v.videoHeight; }
    try { S.ctx.drawImage(v, 0, 0, c.width, c.height); } catch (e) {}
    if (v.requestVideoFrameCallback) { S.rvfc = v.requestVideoFrameCallback(drawLoop); }
    else { S.raf = requestAnimationFrame(drawLoop); }
  }

  function attachCanvas(v) {
    detachMedia();
    var c = mk('canvas', { width: '100%', height: '100%', objectFit: 'contain', background: '#000', display: 'block', pointerEvents: 'none' });
    c.width = v.videoWidth || 640; c.height = v.videoHeight || 360;
    S.viewer.insertBefore(c, S.viewer.firstChild);
    S.canvas = c; S.ctx = c.getContext('2d'); S.mode = 'canvas';
    drawLoop();
  }

  function attachMedia(v) {
    detachMedia();
    var stream = v.srcObject;
    var hasTracks = stream && typeof stream.getVideoTracks === 'function' && stream.getVideoTracks().length > 0;
    if (hasTracks) {
      var vid = mk('video', { width: '100%', height: '100%', objectFit: 'contain', background: '#000', display: 'block', pointerEvents: 'none' });
      vid.__pcClone = true;
      vid.muted = true; vid.defaultMuted = true; vid.autoplay = true; vid.playsInline = true;
      vid.setAttribute('playsinline', ''); vid.setAttribute('muted', '');
      vid.srcObject = stream;
      S.viewer.insertBefore(vid, S.viewer.firstChild);
      S.vid = vid; S.mode = 'stream';
      var p = vid.play();
      if (p && p.catch) { p.catch(function () {}); }
      S.check = setTimeout(function () {
        if (S.mode === 'stream' && S.vid && !S.vid.videoWidth && S.src) { toast('Mode miroir'); attachCanvas(S.src); }
      }, 2500);
    } else {
      attachCanvas(v);
    }
  }

  /* ---------- vrai Picture-in-Picture (expérimental) ---------- */
  function startPiP() {
    var media = null;
    if (S.mode === 'stream') { media = S.vid; }
    else if (S.canvas && S.canvas.captureStream) {
      try {
        var pv = mk('video', { position: 'fixed', left: '0', bottom: '0', width: '2px', height: '2px', opacity: '0.01', pointerEvents: 'none' });
        pv.__pcClone = true; pv.muted = true; pv.playsInline = true;
        pv.setAttribute('playsinline', '');
        pv.srcObject = S.canvas.captureStream(30);
        document.documentElement.appendChild(pv);
        S.pipVideo = pv;
        var pp = pv.play(); if (pp && pp.catch) { pp.catch(function () {}); }
        media = pv;
      } catch (e) { toast('PiP indisponible dans ce mode'); return; }
    }
    if (!media) { toast('PiP indisponible'); return; }
    try {
      if (media.webkitSupportsPresentationMode && media.webkitSupportsPresentationMode('picture-in-picture')) {
        media.webkitSetPresentationMode('picture-in-picture'); return;
      }
      if (media.requestPictureInPicture) {
        media.requestPictureInPicture().catch(function () { toast('PiP refusé par iOS'); }); return;
      }
    } catch (e) {}
    toast('PiP indisponible');
  }

  /* ---------- interface du lecteur ---------- */
  function addButton(bar, label, fn) {
    var b = mk('div', {
      minWidth: '34px', height: '28px', padding: '0 8px', marginLeft: '6px', borderRadius: '14px',
      background: 'rgba(0,0,0,.55)', color: '#fff', font: '600 14px/28px -apple-system, sans-serif',
      textAlign: 'center', border: '1px solid rgba(255,255,255,.3)', webkitTapHighlightColor: 'transparent'
    });
    b.textContent = label; b.__pcBtn = true;
    b.addEventListener('click', function (e) { e.stopPropagation(); fn(); });
    bar.appendChild(b);
  }
  /* Si la mauvaise vidéo est choisie : passe à la suivante. */
  function cycleSource() {
    var c = candidates();
    if (c.length < 2) { toast('Une seule vidéo détectée'); return; }
    var idx = c.indexOf(S.src);
    var n = (idx + 1) % c.length;
    S.src = c[n];
    S.ratio = S.src.videoWidth / S.src.videoHeight;
    attachMedia(S.src);
    applySize();
    toast('Vidéo ' + (n + 1) + '/' + c.length);
  }
  function toggleFit() {
    if (!S.fitted) { S.prevWidth = S.width; S.width = 99999; S.fitted = true; applySize(); S.viewer.style.left = '4px'; S.viewer.style.top = '4px'; }
    else { S.width = S.prevWidth || 360; S.fitted = false; applySize(); }
  }
  function buildBar() {
    var bar = mk('div', {
      position: 'absolute', top: '0', left: '0', right: '0', padding: '6px', display: 'flex',
      justifyContent: 'flex-end', pointerEvents: 'none'
    });
    var holder = mk('div', { display: 'flex', pointerEvents: 'auto' });
    addButton(holder, '↻', cycleSource);
    addButton(holder, '⤢', toggleFit);
    addButton(holder, 'PiP', startPiP);
    addButton(holder, '✕', function () { closeViewer(); });
    bar.appendChild(holder);
    S.viewer.appendChild(bar);
  }

  function bindGestures(el) {
    var pts = {}, startDist = 1, startW = 0;
    function n() { return Object.keys(pts).length; }
    function dist() {
      var ids = Object.keys(pts), a = pts[ids[0]], b = pts[ids[1]];
      return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
    }
    el.addEventListener('pointerdown', function (e) {
      if (e.target && e.target.__pcBtn) { return; }
      try { el.setPointerCapture(e.pointerId); } catch (x) {}
      pts[e.pointerId] = { x: e.clientX, y: e.clientY };
      if (n() === 2) { startDist = dist() || 1; startW = S.width; S.fitted = false; }
      e.preventDefault();
    });
    el.addEventListener('pointermove', function (e) {
      var p = pts[e.pointerId];
      if (!p) { return; }
      var dx = e.clientX - p.x, dy = e.clientY - p.y;
      p.x = e.clientX; p.y = e.clientY;
      if (n() === 1) {
        var r = el.getBoundingClientRect();
        el.style.left = (r.left + dx) + 'px';
        el.style.top = (r.top + dy) + 'px';
      } else if (n() >= 2) {
        S.width = startW * dist() / startDist;
        applySize();
      }
      e.preventDefault();
    });
    function up(e) {
      delete pts[e.pointerId];
      if (n() === 0) { clamp(); }
    }
    el.addEventListener('pointerup', up);
    el.addEventListener('pointercancel', up);
  }

  function openViewer() {
    var v = pickVideo();
    if (!v) { return; }
    closeViewer();
    S.src = v;
    S.ratio = v.videoWidth / v.videoHeight;
    S.width = Math.min(window.innerWidth * 0.9, 520);
    S.fitted = false;
    var el = mk('div', {
      position: 'fixed', left: '8px', top: '60px', zIndex: Z, background: '#000', borderRadius: '12px',
      overflow: 'hidden', boxShadow: '0 6px 30px rgba(0,0,0,.6)', border: '1px solid rgba(255,255,255,.25)',
      touchAction: 'none', userSelect: 'none', webkitUserSelect: 'none'
    });
    S.viewer = el;
    document.documentElement.appendChild(el);
    attachMedia(v);
    buildBar();
    bindGestures(el);
    applySize();
    S.timer = setInterval(sync, 1000);
    refreshLauncher();
  }

  function closeViewer() {
    clearInterval(S.timer);
    detachMedia();
    if (S.viewer && S.viewer.parentNode) { S.viewer.parentNode.removeChild(S.viewer); }
    S.viewer = null; S.src = null;
    refreshLauncher();
  }

  /* ---------- bouton d'ouverture ---------- */
  function ensureLauncher() {
    if (S.launcher && S.launcher.isConnected) { return S.launcher; }
    var b = mk('div', {
      position: 'fixed', right: '10px', bottom: '96px', width: '46px', height: '46px', borderRadius: '23px',
      background: 'rgba(0,0,0,.65)', color: '#fff', font: '600 20px/46px -apple-system, sans-serif',
      textAlign: 'center', zIndex: Z, border: '1px solid rgba(255,255,255,.35)', display: 'none',
      touchAction: 'manipulation', webkitTapHighlightColor: 'transparent'
    });
    b.textContent = '⧉';
    b.addEventListener('click', function (e) { e.stopPropagation(); if (S.viewer) { closeViewer(); } else { openViewer(); } });
    document.documentElement.appendChild(b);
    S.launcher = b;
    return b;
  }
  function refreshLauncher(found) {
    var b = ensureLauncher();
    if (found === undefined) { found = !!pickVideo(); }
    b.style.display = (found || S.viewer) ? 'block' : 'none';
    b.textContent = S.viewer ? '✕' : '⧉';
  }

  /* ---------- surveillance (flux relancé, changement de format…) ---------- */
  function sync() {
    if (document.hidden) { return; }
    var v = pickVideo();
    if (!S.viewer) { refreshLauncher(!!v); return; }
    var gone = !S.src || !S.src.isConnected || !usable(S.src);
    if (gone && v && v !== S.src) {
      S.src = v; attachMedia(v);
    }
    if (S.src && S.src.videoWidth) {
      var r = S.src.videoWidth / S.src.videoHeight;
      if (Math.abs(r - S.ratio) > 0.01) { S.ratio = r; applySize(); }
    }
    refreshLauncher(!!v);
  }

  window.addEventListener('resize', function () { applySize(); });
  window.addEventListener('orientationchange', function () { setTimeout(applySize, 300); });
  setInterval(function () { if (!S.viewer) { sync(); } }, 2000);

  window.__pleinCadre = { open: openViewer, close: closeViewer };
})();

"""#
}
