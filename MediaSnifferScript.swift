// Fichier généré depuis Scripts/MediaSniffer.js — modifier le .js puis régénérer.
import Foundation

enum MediaSnifferScript {
    private static let template = #"""
/* Détection des médias téléchargeables d'une page (fichiers, flux HLS, médias blob, flux MSE).
 * Ne fait que SIGNALER des adresses à l'app. Aucune donnée n'est envoyée sur Internet. */
(function () {
  'use strict';
  var CFG = __CFG__;
  if (window.__mcInstalled) { return; }
  try { Object.defineProperty(window, '__mcInstalled', { value: true }); } catch (e) { window.__mcInstalled = true; }

  var seen = {}, refs = {}, msUrls = {}, recs = [], capBytes = 0, nref = 0;
  var CAP = 250 * 1024 * 1024;
  var SKIP = /\.(ts|m4s|cmfv|cmfa|cmft|aac|vtt|webvtt|srt|jpe?g|png|gif|webp|svg|css|js|json|woff2?|ico|html?)$/i;

  function post(o) { try { window.webkit.messageHandlers[CFG.handler].postMessage(o); } catch (e) {} }
  function abs(u) { try { return new URL(String(u), location.href).href; } catch (e) { return ''; } }
  function pathOf(u) { return String(u).split('#')[0].split('?')[0]; }

  function kindOf(url, ctype) {
    var p = pathOf(url).toLowerCase(), c = ctype || '';
    if (/\.m3u8$/.test(p) || /mpegurl/i.test(c)) { return 'hls'; }
    if (/\.mpd$/.test(p) || /dash\+xml/i.test(c)) { return 'dash'; }
    if (/\.(mp4|m4v|mov|webm|mkv|ogv|mp3|m4a|ogg|oga|wav|flac|opus)$/.test(p)) { return 'file'; }
    if (/^(video|audio)\//i.test(c) && !/mp2t|iso\.segment/i.test(c)) { return 'file'; }
    return '';
  }

  function report(url, kind, extra) {
    url = abs(url);
    if (!url) { return; }
    if (kind !== 'blob' && kind !== 'mse' && !/^https?:/i.test(url)) { return; }
    if (kind !== 'blob' && kind !== 'mse' && SKIP.test(pathOf(url))) { return; }
    var sig = ((extra && extra.drm) ? 'd' : '-') + ((extra && extra.live) ? 'l' : '-');
    var key = kind + '|' + url;
    if (seen[key] === sig) { return; }
    seen[key] = sig;
    var o = { t: 'cand', kind: kind, url: url, title: document.title || '', page: location.href };
    if (extra) { for (var k in extra) { if (Object.prototype.hasOwnProperty.call(extra, k)) { o[k] = extra[k]; } } }
    post(o);
  }

  /* ---------- 1) requêtes réseau ---------- */
  try {
    var _fetch = window.fetch;
    if (typeof _fetch === 'function') {
      window.fetch = function (input) {
        var url = '';
        try { url = (typeof input === 'string') ? input : ((input && input.url) || String(input)); } catch (e) {}
        var p = _fetch.apply(this, arguments);
        try {
          var k0 = kindOf(url, '');
          if (k0) { report(url, k0); }
          p.then(function (res) {
            try {
              var ct = res.headers.get('content-type') || '';
              var k = kindOf(res.url || url, ct);
              if (k) { report(res.url || url, k, { size: parseInt(res.headers.get('content-length') || '0', 10) || 0 }); }
            } catch (e) {}
          }, function () {});
        } catch (e) {}
        return p;
      };
    }
  } catch (e) {}

  try {
    var _open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (m, url) {
      try {
        var u = String(url), k = kindOf(u, '');
        if (k) { report(u, k); }
        this.addEventListener('loadend', function () {
          try {
            var ct = this.getResponseHeader('content-type') || '';
            var ru = this.responseURL || u, k2 = kindOf(ru, ct);
            if (k2) { report(ru, k2); }
          } catch (e) {}
        });
      } catch (e) {}
      return _open.apply(this, arguments);
    };
  } catch (e) {}

  try {
    new PerformanceObserver(function (list) {
      list.getEntries().forEach(function (e) {
        var k = kindOf(e.name, '');
        if (!k && (e.initiatorType === 'video' || e.initiatorType === 'audio')) { k = 'file'; }
        if (k) { report(e.name, k, { size: e.encodedBodySize || 0 }); }
      });
    }).observe({ type: 'resource', buffered: true });
  } catch (e) {}

  /* ---------- 2) MediaSource (DASH, flux chiffrés/segmentés) ---------- */
  try {
    var MSs = [];
    if (typeof MediaSource !== 'undefined') { MSs.push(MediaSource); }
    if (typeof ManagedMediaSource !== 'undefined') { MSs.push(ManagedMediaSource); }
    var _cou = URL.createObjectURL;
    URL.createObjectURL = function (o) {
      var u = _cou.apply(this, arguments);
      try { for (var i = 0; i < MSs.length; i++) { if (o instanceof MSs[i]) { msUrls[u] = o; } } } catch (e) {}
      return u;
    };
    if (CFG.mse) {
      MSs.forEach(function (MS) {
        var _add = MS.prototype.addSourceBuffer;
        MS.prototype.addSourceBuffer = function (mime) {
          var sb = _add.apply(this, arguments);
          try { sb.__mcRec = { ms: this, mime: String(mime), chunks: [], bytes: 0, overflow: false }; recs.push(sb.__mcRec); } catch (e) {}
          return sb;
        };
      });
      if (typeof SourceBuffer !== 'undefined') {
        var _append = SourceBuffer.prototype.appendBuffer;
        SourceBuffer.prototype.appendBuffer = function (data) {
          try {
            var r = this.__mcRec;
            if (r && !r.overflow) {
              var u8 = (data instanceof ArrayBuffer) ? new Uint8Array(data.slice(0))
                       : new Uint8Array(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength));
              if (capBytes + u8.length > CAP) { r.overflow = true; }
              else { r.chunks.push(u8); r.bytes += u8.length; capBytes += u8.length; }
            }
          } catch (e) {}
          return _append.apply(this, arguments);
        };
      }
    }
  } catch (e) {}

  /* ---------- 3) éléments <video>/<audio> et liens directs ---------- */
  function scan() {
    try {
      var els = document.querySelectorAll('video, audio'), i;
      for (i = 0; i < els.length; i++) {
        var v = els[i];
        var src = v.currentSrc || v.getAttribute('src') || '';
        var drm = !!v.mediaKeys, live = (v.duration === Infinity);
        var isMS = false;
        if (!src && v.srcObject && typeof v.srcObject.getTracks !== 'function') { isMS = true; src = 'mediasource:' + (v.__mcRef || ''); }
        if (/^blob:/i.test(src)) { isMS = !!msUrls[src]; }
        if (isMS || /^blob:/i.test(src)) {
          if (!v.__mcRef) { v.__mcRef = 'r' + (++nref) + '_' + Math.random().toString(36).slice(2, 8); }
          refs[v.__mcRef] = v;
          var tag = isMS ? 'mediasource://' + v.__mcRef : src;
          report(tag, isMS ? 'mse' : 'blob', { ref: v.__mcRef, drm: drm, live: live, capture: !!CFG.mse });
        } else if (src) {
          var k = kindOf(src, '') || 'file';
          report(src, k, { drm: drm, live: live });
        }
        var srcs = v.querySelectorAll ? v.querySelectorAll('source[src]') : [];
        for (var j = 0; j < srcs.length; j++) {
          var su = srcs[j].src;
          if (su && !/^blob:/i.test(su)) { report(su, kindOf(su, srcs[j].type || '') || 'file', { drm: drm }); }
        }
      }
      var as = document.querySelectorAll('a[href]'), n = 0;
      for (i = 0; i < as.length && n < 40; i++) {
        var h = as[i].href;
        if (h && /\.(mp4|m4v|mov|webm|mp3|m4a|m3u8)(\?|#|$)/i.test(h)) { report(h, kindOf(h, '') || 'file'); n++; }
      }
    } catch (e) {}
  }
  setInterval(scan, 1500);
  try { document.addEventListener('loadedmetadata', scan, true); document.addEventListener('playing', scan, true); } catch (e) {}

  /* ---------- 4) récupération des données d'un média blob / MSE ---------- */
  function b64(u8) {
    var s = '', n = u8.length, i;
    for (i = 0; i < n; i += 0x8000) { s += String.fromCharCode.apply(null, u8.subarray(i, Math.min(i + 0x8000, n))); }
    return btoa(s);
  }
  var SLICE = 768 * 1024;
  async function stream(job, track, mime, parts) {
    var buf = new Uint8Array(SLICE), fill = 0, count = 0;
    async function emit(len) {
      post({ t: 'chunk', job: job, track: track, mime: mime, i: count++, b64: b64(buf.subarray(0, len)) });
      if (count % 4 === 0) { await new Promise(function (r) { setTimeout(r, 0); }); }
    }
    for (var p = 0; p < parts.length; p++) {
      var part = parts[p], off = 0;
      while (off < part.length) {
        var n = Math.min(SLICE - fill, part.length - off);
        buf.set(part.subarray(off, off + n), fill); fill += n; off += n;
        if (fill === SLICE) { await emit(SLICE); fill = 0; }
      }
    }
    if (fill > 0) { await emit(fill); }
    return count;
  }

  function isInit(u8) {
    if (u8.length >= 8) {
      var t = String.fromCharCode(u8[4], u8[5], u8[6], u8[7]);
      if (t === 'ftyp' || t === 'moov') { return true; }
    }
    return u8.length >= 4 && u8[0] === 0x1A && u8[1] === 0x45 && u8[2] === 0xDF && u8[3] === 0xA3;
  }

  /* Une qualité qui change en cours de lecture crée plusieurs « groupes » (init + segments) :
   * on garde le plus volumineux pour obtenir un fichier cohérent. */
  function bestGroup(chunks) {
    var groups = [], cur = null, i;
    for (i = 0; i < chunks.length; i++) {
      if (isInit(chunks[i]) || !cur) { cur = { parts: [], bytes: 0 }; groups.push(cur); }
      cur.parts.push(chunks[i]); cur.bytes += chunks[i].length;
    }
    var best = null;
    for (i = 0; i < groups.length; i++) { if (!best || groups[i].bytes > best.bytes) { best = groups[i]; } }
    return best;
  }

  async function grabMSE(v, job) {
    if (!isFinite(v.duration) || v.duration <= 0) { return { error: 'live' }; }
    if (v.mediaKeys) { return { error: 'drm' }; }
    var ms = msUrls[v.currentSrc] || v.srcObject;
    var mine = recs.filter(function (r) { return r.ms === ms && r.bytes > 0; });
    if (!mine.length) { return { error: CFG.mse ? 'norec' : 'off' }; }
    var tracks = [], partial = false, k;
    for (k = 0; k < mine.length; k++) {
      var g = bestGroup(mine[k].chunks);
      if (!g) { continue; }
      var id = 't' + k, cnt = await stream(job, id, mine[k].mime, g.parts);
      tracks.push({ track: id, mime: mine[k].mime, count: cnt, bytes: g.bytes });
      if (mine[k].overflow) { partial = true; }
    }
    var cov = 0;
    try { var b = v.buffered, tot = 0; for (k = 0; k < b.length; k++) { tot += b.end(k) - b.start(k); } cov = tot / v.duration; } catch (e) {}
    return { tracks: tracks, partial: partial, coverage: cov };
  }

  async function grabBlob(v, job) {
    var url = v.currentSrc || v.getAttribute('src');
    var res = await fetch(url);
    var blob = await res.blob();
    var u8 = new Uint8Array(await blob.arrayBuffer());
    var cnt = await stream(job, 't0', blob.type || 'video/mp4', [u8]);
    return { tracks: [{ track: 't0', mime: blob.type || 'video/mp4', count: cnt, bytes: u8.length }], partial: false, coverage: 1 };
  }

  var api = {
    grab: async function (ref, job) {
      try {
        var v = refs[ref];
        if (!v) { return { error: 'gone' }; }
        return msUrls[v.currentSrc] || (v.srcObject && typeof v.srcObject.getTracks !== 'function') ? await grabMSE(v, job) : await grabBlob(v, job);
      } catch (e) { return { error: 'exc', message: String(e) }; }
    },
    scan: scan
  };
  try { Object.defineProperty(window, CFG.api, { value: api, configurable: true }); } catch (e) { window[CFG.api] = api; }
  scan();
})();

"""#

    static func source(config: MediaConfig.Payload) -> String {
        let data = (try? JSONEncoder().encode(config)) ?? Data()
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return template.replacingOccurrences(of: "__CFG__", with: json)
    }
}
