// Fichier généré depuis Scripts/VirtualCam.js — modifier le .js puis régénérer.
import Foundation

enum VirtualCamScript {
    private static let template = #"""
/* Caméra virtuelle : quand une page demande la caméra, lui répondre avec une vidéo enregistrée.
 * Un bandeau (texte personnalisable) est TOUJOURS incrusté dans l'image pour indiquer
 * clairement qu'il s'agit d'une vidéo et non d'un direct. */
(function () {
  'use strict';
  var CFG = __CFG__;
  var md = navigator.mediaDevices;
  if (!md || typeof md.getUserMedia !== 'function' || window.__vcamInstalled) { return; }
  window.__vcamInstalled = true;

  var DEFAULT_TEXT = 'Vidéo enregistrée';
  var TEXT = (CFG.text && String(CFG.text).trim()) ? String(CFG.text).trim().slice(0, 40) : DEFAULT_TEXT;
  var DEVICE_ID = 'vcam-virtual-camera';
  var realGUM = md.getUserMedia.bind(md);
  var realEnum = typeof md.enumerateDevices === 'function' ? md.enumerateDevices.bind(md) : null;

  function define(obj, name, fn) {
    try { Object.defineProperty(obj, name, { value: fn, configurable: true, writable: true }); }
    catch (e) { obj[name] = fn; }
  }

  /* ---------- réception de la vidéo (envoyée par l'app, par morceaux) ---------- */
  var videoPromise = null;
  function loadVideo() {
    if (videoPromise) { return videoPromise; }
    videoPromise = new Promise(function (resolve, reject) {
      var parts = [];
      var timer = setTimeout(function () { reject(new Error('timeout')); }, 180000);
      window[CFG.fn] = function (i, b64, last) {
        try {
          if (b64) {
            var bin = atob(b64), arr = new Uint8Array(bin.length);
            for (var k = 0; k < bin.length; k++) { arr[k] = bin.charCodeAt(k); }
            parts.push(arr);
          }
          if (last) {
            clearTimeout(timer);
            var v = document.createElement('video');
            v.muted = (CFG.audio !== 'video');
            v.loop = true;
            v.playsInline = true;
            v.setAttribute('playsinline', '');
            v.setAttribute('data-vcam', '1');          // repère : jamais proposée par le lecteur plein cadre
            v.style.cssText = 'position:fixed;left:0;bottom:0;width:2px;height:2px;opacity:0.01;pointer-events:none;';
            v.src = URL.createObjectURL(new Blob(parts, { type: 'video/mp4' }));
            parts = [];
            document.documentElement.appendChild(v);
            var p = v.play();
            if (p && p.catch) { p.catch(function () { v.muted = true; try { v.play(); } catch (e) {} }); }
            resolve(v);
          }
        } catch (e) { clearTimeout(timer); reject(e); }
      };
      try { window.webkit.messageHandlers[CFG.handler].postMessage({ cmd: 'need' }); }
      catch (e) { clearTimeout(timer); reject(e); }
    });
    videoPromise.catch(function () { videoPromise = null; });
    return videoPromise;
  }

  function waitReady(v) {
    return new Promise(function (resolve) {
      if (v.readyState >= 2 && v.videoWidth) { resolve(); return; }
      var done = false;
      function fin() { if (!done) { done = true; resolve(); } }
      v.addEventListener('loadeddata', fin);
      setTimeout(fin, 8000);
    });
  }

  /* ---------- bandeau d'information (toujours dessiné) ---------- */
  function roundRect(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.arcTo(x + w, y, x + w, y + h, r);
    ctx.arcTo(x + w, y + h, x, y + h, r);
    ctx.arcTo(x, y + h, x, y, r);
    ctx.arcTo(x, y, x + w, y, r);
    ctx.closePath();
  }
  function drawBanner(ctx, w, h) {
    var fs = Math.max(14, Math.round(h * 0.042));
    var m = Math.round(fs * 0.8);
    ctx.save();
    ctx.font = '600 ' + fs + 'px -apple-system, Helvetica, Arial, sans-serif';
    ctx.textBaseline = 'middle';
    var pad = Math.round(fs * 0.6);
    var bw = ctx.measureText(TEXT).width + pad * 2;
    if (bw > w - 2 * m) {                       // texte trop long : on réduit la police
      fs = Math.max(8, Math.floor(fs * (w - 2 * m) / bw));
      ctx.font = '600 ' + fs + 'px -apple-system, Helvetica, Arial, sans-serif';
      pad = Math.round(fs * 0.6);
      bw = ctx.measureText(TEXT).width + pad * 2;
    }
    var bh = Math.round(fs + pad * 1.2);
    var corner = String(CFG.corner || 'tl');
    var x = corner.charAt(1) === 'r' ? w - m - bw : m;
    var y = corner.charAt(0) === 'b' ? h - m - bh : m;
    roundRect(ctx, x, y, bw, bh, bh / 2);
    ctx.fillStyle = 'rgba(20,20,24,0.78)';
    ctx.fill();
    ctx.strokeStyle = 'rgba(255,255,255,0.55)';
    ctx.lineWidth = Math.max(1, fs * 0.06);
    ctx.stroke();
    ctx.fillStyle = '#ffffff';
    ctx.fillText(TEXT, x + pad, y + bh / 2 + 1);
    ctx.restore();
  }

  /* Repère les flux/pistes de la caméra virtuelle (lisible par le lecteur plein cadre). */
  function markIds(list) {
    try {
      var root = document.documentElement;
      var cur = root.getAttribute('data-vcam-ids');
      root.setAttribute('data-vcam-ids', (cur ? cur + ',' : '') + list.join(','));
    } catch (e) {}
  }
  function markStream(stream) {
    var ids = [stream.id];
    if (stream.getTracks) { stream.getTracks().forEach(function (t) { ids.push(t.id); }); }
    markIds(ids);
    if (stream.clone) {
      var sc = stream.clone.bind(stream);
      define(stream, 'clone', function () { var c = sc(); markStream(c); return c; });
    }
  }

  /* ---------- fabrication du faux flux caméra ---------- */
  function pick(c) {
    if (!c) { return 0; }
    if (typeof c === 'number') { return c; }
    return c.exact || c.ideal || c.max || c.min || 0;
  }
  function even(n) { return Math.max(160, Math.round(n / 2) * 2); }

  function makeStream(v, vc) {
    var o = (vc && typeof vc === 'object') ? vc : {};
    var w = pick(o.width), h = pick(o.height);
    var tw = 1280, th = 720;
    if (w && h) { tw = w; th = h; }
    else if (w) { tw = w; th = Math.round(w * 9 / 16); }
    else if (h) { th = h; tw = Math.round(h * 16 / 9); }
    tw = even(Math.min(tw, 1920)); th = even(Math.min(th, 1920));
    var fps = Math.min(30, Math.max(5, pick(o.frameRate) || 30));

    var canvas = document.createElement('canvas');
    canvas.width = tw; canvas.height = th;
    var ctx = canvas.getContext('2d');

    function draw() {
      ctx.fillStyle = '#000000';
      ctx.fillRect(0, 0, tw, th);
      if (v.videoWidth) {
        var s = Math.min(tw / v.videoWidth, th / v.videoHeight);
        var dw = v.videoWidth * s, dh = v.videoHeight * s;
        ctx.save();
        if (CFG.mirror) { ctx.translate(tw, 0); ctx.scale(-1, 1); }
        ctx.drawImage(v, (tw - dw) / 2, (th - dh) / 2, dw, dh);
        ctx.restore();
      }
      drawBanner(ctx, tw, th);                  // toujours présent
    }
    draw();
    var timer = setInterval(draw, Math.round(1000 / fps));

    var stream = canvas.captureStream(fps);
    var vt = stream.getVideoTracks()[0];
    markStream(stream);
    if (vt) {
      if (vt.clone) {
        var tc = vt.clone.bind(vt);
        define(vt, 'clone', function () { var c = tc(); markIds([c.id]); return c; });
      }
      define(vt, 'label', CFG.label);
      define(vt, 'getSettings', function () {
        return { width: tw, height: th, frameRate: fps, aspectRatio: tw / th, facingMode: 'user',
                 deviceId: DEVICE_ID, groupId: 'vcam' };
      });
      var origStop = vt.stop ? vt.stop.bind(vt) : function () {};
      define(vt, 'stop', function () { clearInterval(timer); origStop(); });
    }
    return stream;
  }

  function addAudio(stream, constraints, v) {
    if (!constraints.audio) { return Promise.resolve(); }
    if (CFG.audio === 'mic') {
      return realGUM({ audio: constraints.audio }).then(function (ms) {
        ms.getAudioTracks().forEach(function (t) { stream.addTrack(t); });
      }).catch(function () {});               // micro refusé : on continue sans son
    }
    if (CFG.audio === 'video') {
      try {
        if (!v.__vcDest) {
          var AC = window.AudioContext || window.webkitAudioContext;
          var ac = new AC();
          var src = ac.createMediaElementSource(v);
          v.__vcDest = ac.createMediaStreamDestination();
          src.connect(v.__vcDest);
          if (ac.resume) { ac.resume(); }
        }
        v.__vcDest.stream.getAudioTracks().forEach(function (t) { stream.addTrack(t); });
      } catch (e) {}
    }
    return Promise.resolve();
  }

  /* ---------- remplacement des fonctions du navigateur ---------- */
  define(md, 'getUserMedia', function (constraints) {
    constraints = constraints || {};
    if (!constraints.video) { return realGUM(constraints); }
    return loadVideo().then(function (v) {
      return waitReady(v).then(function () {
        var stream = makeStream(v, constraints.video);
        return addAudio(stream, constraints, v).then(function () { return stream; });
      });
    }, function () {
      throw new DOMException('Caméra virtuelle indisponible', 'NotReadableError');
    });
  });

  if (realEnum) {
    define(md, 'enumerateDevices', function () {
      return realEnum().catch(function () { return []; }).then(function (list) {
        var out = list.filter(function (d) { return d.kind !== 'videoinput'; });
        var dev = { deviceId: DEVICE_ID, kind: 'videoinput', label: CFG.label, groupId: 'vcam' };
        dev.toJSON = function () { return { deviceId: DEVICE_ID, kind: 'videoinput', label: CFG.label, groupId: 'vcam' }; };
        try { if (typeof MediaDeviceInfo !== 'undefined') { Object.setPrototypeOf(dev, MediaDeviceInfo.prototype); } } catch (e) {}
        out.unshift(dev);
        return out;
      });
    });
  }
})();

"""#

    static func source(config: VCamConfig) -> String {
        let data = (try? JSONEncoder().encode(config)) ?? Data()
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return template.replacingOccurrences(of: "__CFG__", with: json)
    }
}
