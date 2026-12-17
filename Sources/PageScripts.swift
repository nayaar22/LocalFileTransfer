// Fichier généré par Scripts/gen_pagescripts.py — ne pas modifier à la main.
import Foundation

enum PageScripts {
    static let reader = #"""
(function () {
  var ID = '__nova_reader';
  var old = document.getElementById(ID);
  if (old) {
    var prev = old.getAttribute('data-prev-overflow') || '';
    old.remove(); document.documentElement.style.overflow = prev; return 'off';
  }
  function textLen(el) { return (el.innerText || el.textContent || '').trim().length; }
  var best = null, bestScore = 0, i;
  var named = document.querySelectorAll('article, [role="main"], main');
  for (i = 0; i < named.length; i++) { var l = textLen(named[i]); if (l > bestScore * 1.2 && l > 400) { best = named[i]; bestScore = l; } }
  if (!best) {
    var blocks = document.querySelectorAll('div, section');
    for (i = 0; i < blocks.length; i++) {
      var ps = blocks[i].querySelectorAll(':scope > p, :scope > div > p'), sc = 0, j;
      for (j = 0; j < ps.length; j++) { var t = (ps[j].innerText || '').trim(); if (t.length > 60) { sc += t.length + (t.split(',').length * 5); } }
      if (sc > bestScore) { best = blocks[i]; bestScore = sc; }
    }
  }
  if (!best || bestScore < 300) { return 'none'; }
  var clone = best.cloneNode(true);
  var junk = clone.querySelectorAll('script, style, noscript, iframe, form, nav, aside, footer, button, input, select, textarea, svg, [role="navigation"], [role="complementary"], [aria-hidden="true"], .ad, .ads, .advert, .share, .social, .comments, .related, .newsletter');
  for (i = 0; i < junk.length; i++) { if (junk[i].parentNode) { junk[i].parentNode.removeChild(junk[i]); } }
  var all = clone.querySelectorAll('*');
  for (i = 0; i < all.length; i++) {
    all[i].removeAttribute('style'); all[i].removeAttribute('class'); all[i].removeAttribute('id');
    all[i].removeAttribute('onclick'); all[i].removeAttribute('width'); all[i].removeAttribute('height');
    if (all[i].tagName === 'IMG') {
      var ds = all[i].getAttribute('data-src') || all[i].getAttribute('data-original');
      if (ds && !all[i].getAttribute('src')) { all[i].setAttribute('src', ds); }
    }
    if (all[i].tagName === 'A') { all[i].setAttribute('target', '_self'); }
  }
  var h1 = document.querySelector('h1');
  var title = (h1 && h1.innerText.trim()) || document.title || '';
  var host = document.createElement('div'); host.id = ID;
  host.setAttribute('data-prev-overflow', document.documentElement.style.overflow || '');
  host.style.cssText = 'position:fixed;inset:0;z-index:2147483647;';
  var root = host.attachShadow({ mode: 'open' });
  var themes = [['#ffffff', '#1c1c1e', '#0a60d6'], ['#f4ecd8', '#3b3224', '#8a5a00'], ['#121212', '#e6e6e6', '#6cb2ff']];
  var ti = 0, size = 19;
  try { ti = parseInt(localStorage.getItem('__nova_reader_t') || '0', 10) || 0; size = parseInt(localStorage.getItem('__nova_reader_s') || '19', 10) || 19; } catch (e) {}
  root.innerHTML = '<style>' +
    ':host{all:initial}.w{position:absolute;inset:0;overflow:auto;-webkit-overflow-scrolling:touch;font-family:-apple-system,Georgia,serif;line-height:1.65}' +
    '.bar{position:sticky;top:0;display:flex;gap:10px;justify-content:flex-end;padding:calc(env(safe-area-inset-top) + 8px) 14px 8px;background:inherit;opacity:.96;backdrop-filter:blur(8px)}' +
    'button{font:600 15px -apple-system,sans-serif;border:0;border-radius:10px;padding:8px 14px;background:rgba(128,128,128,.22);color:inherit}' +
    '.c{max-width:680px;margin:0 auto;padding:8px 20px calc(env(safe-area-inset-bottom) + 90px)}' +
    'h1{font-size:1.5em;line-height:1.25;margin:.4em 0 .8em}img,video,figure{max-width:100%;height:auto;border-radius:8px}' +
    'a{color:var(--l)}pre,code{white-space:pre-wrap;font-size:.85em}blockquote{margin-left:0;padding-left:14px;border-left:3px solid rgba(128,128,128,.5);opacity:.85}' +
    '</style><div class="w"><div class="bar"><button id="m">A−</button><button id="p">A+</button><button id="t">◐</button><button id="x">✕</button></div><div class="c"><h1></h1><div id="b"></div></div></div>';
  var w = root.querySelector('.w');
  root.querySelector('h1').textContent = title;
  root.getElementById('b').appendChild(clone);
  function apply() {
    var th = themes[ti % 3];
    w.style.background = th[0]; w.style.color = th[1]; w.style.setProperty('--l', th[2]); w.style.fontSize = size + 'px';
    try { localStorage.setItem('__nova_reader_t', String(ti)); localStorage.setItem('__nova_reader_s', String(size)); } catch (e) {}
  }
  apply();
  root.getElementById('m').onclick = function () { size = Math.max(13, size - 2); apply(); };
  root.getElementById('p').onclick = function () { size = Math.min(34, size + 2); apply(); };
  root.getElementById('t').onclick = function () { ti = (ti + 1) % 3; apply(); };
  root.getElementById('x').onclick = function () { host.remove(); document.documentElement.style.overflow = host.getAttribute('data-prev-overflow'); };
  document.documentElement.style.overflow = 'hidden';
  document.documentElement.appendChild(host);
  return 'on';
})();

"""#

    static let cleaner = #"""
(function () {
  var kind = '__KIND__';
  if (kind === 'unlock') {
    var st = document.getElementById('__nova_unlock');
    if (!st) {
      st = document.createElement('style'); st.id = '__nova_unlock';
      st.textContent = '*{-webkit-user-select:text!important;user-select:text!important;-webkit-touch-callout:default!important}';
      (document.head || document.documentElement).appendChild(st);
      ['copy', 'cut', 'paste', 'contextmenu', 'selectstart', 'dragstart'].forEach(function (ev) {
        document.addEventListener(ev, function (e) { e.stopImmediatePropagation(); }, true);
      });
      document.oncontextmenu = null; document.onselectstart = null; document.oncopy = null;
    }
    return 'ok';
  }
  var removed = 0, vw = window.innerWidth, vh = window.innerHeight;
  var words = /(modal|overlay|popup|paywall|consent|cookie|gdpr|newsletter|interstitial|backdrop|lightbox|subscribe)/i;
  var els = document.body ? document.body.querySelectorAll('*') : [];
  for (var i = 0; i < els.length; i++) {
    var el = els[i];
    if (el.id === '__nova_reader') { continue; }
    var cs = getComputedStyle(el);
    if (cs.position !== 'fixed' && cs.position !== 'sticky') { continue; }
    var r = el.getBoundingClientRect();
    var cover = (r.width * r.height) / Math.max(1, vw * vh);
    var tag = (el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : '');
    var z = parseInt(cs.zIndex, 10) || 0;
    if ((cover > 0.25 && z > 0) || (words.test(tag) && cover > 0.04) || (cs.position === 'sticky' && cover > 0.4 && z > 5)) {
      el.parentNode && el.parentNode.removeChild(el); removed++;
    }
  }
  [document.documentElement, document.body].forEach(function (n) {
    if (!n) { return; }
    n.style.setProperty('overflow', 'auto', 'important'); n.style.setProperty('position', 'static', 'important'); n.style.setProperty('height', 'auto', 'important');
    n.className = (n.className || '').toString().replace(/\b(no-?scroll|modal-open|overflow-hidden|noscroll|is-locked|scroll-lock)\b/g, '');
  });
  return String(removed);
})();

"""#

    static let dark = #"""
(function () {
  var on = __ON__;
  var el = document.getElementById('__nova_dark');
  if (!on) { if (el) { el.remove(); } return 'off'; }
  if (el) { return 'on'; }
  el = document.createElement('style'); el.id = '__nova_dark';
  el.textContent = 'html{background:#fff!important;filter:invert(1) hue-rotate(180deg)!important}' +
    'img,video,canvas,picture,iframe,svg image,[style*="background-image"]{filter:invert(1) hue-rotate(180deg)!important}';
  (document.head || document.documentElement).appendChild(el);
  return 'on';
})();

"""#

    static let userScriptWrapper = #"""
(function () {
  var M = __META__;
  function esc(s) { return s.replace(/[.+?^${}()|[\]\\]/g, '\\$&'); }
  function toRe(p) {
    try {
      if (p === '<all_urls>') { return /^https?:\/\//i; }
      if (p.length > 2 && p.charAt(0) === '/' && p.charAt(p.length - 1) === '/') { return new RegExp(p.slice(1, -1), 'i'); }
      var m = /^(\*|https?|file|ftp):\/\/(\*|\*\.[^\/*]+|[^\/*]*)(\/.*)?$/.exec(p);
      if (m) {
        var scheme = m[1] === '*' ? 'https?' : m[1];
        var host = m[2] === '*' ? '[^/]+' : (m[2].indexOf('*.') === 0 ? '([^/]+\\.)?' + esc(m[2].slice(2)) : esc(m[2]));
        var path = esc(m[3] || '/').replace(/\*/g, '.*');
        return new RegExp('^' + scheme + ':\\/\\/' + host + path + '$', 'i');
      }
      return new RegExp('^' + esc(p).replace(/\*/g, '.*') + '$', 'i');
    } catch (e) { return null; }
  }
  function any(list, url) {
    for (var i = 0; i < list.length; i++) { var r = toRe(list[i]); if (r && r.test(url)) { return true; } }
    return false;
  }
  var url = location.href;
  if (!/^https?:/i.test(url) && !(M.matches || []).length) { return; }
  if ((M.matches || []).length ? !any(M.matches, url) : !/^https?:/i.test(url)) { return; }
  if (any(M.excludes || [], url)) { return; }
  if (window.top !== window && !M.frames) { return; }

  var KEY = '__nova_gm_' + M.id + '_';
  function GM_addStyle(css) {
    var s = document.createElement('style'); s.textContent = css;
    (document.head || document.documentElement).appendChild(s); return s;
  }
  function GM_getValue(k, d) {
    try { var v = localStorage.getItem(KEY + k); return v === null ? d : JSON.parse(v); } catch (e) { return d; }
  }
  function GM_setValue(k, v) { try { localStorage.setItem(KEY + k, JSON.stringify(v)); } catch (e) {} }
  function GM_deleteValue(k) { try { localStorage.removeItem(KEY + k); } catch (e) {} }
  function GM_log() { try { console.log.apply(console, ['[' + M.name + ']'].concat([].slice.call(arguments))); } catch (e) {} }
  function GM_openInTab(u) { window.open(u, '_blank'); }
  function GM_setClipboard(t) { try { navigator.clipboard.writeText(String(t)); } catch (e) {} }
  var GM_info = { script: { name: M.name, version: M.version || '', namespace: 'nova' }, scriptHandler: 'Nova', version: '1' };
  var unsafeWindow = window;

  function run() {
    try {
      (function (GM_addStyle, GM_getValue, GM_setValue, GM_deleteValue, GM_log, GM_openInTab, GM_setClipboard, GM_info, unsafeWindow) {
__CODE__
      }).call(window, GM_addStyle, GM_getValue, GM_setValue, GM_deleteValue, GM_log, GM_openInTab, GM_setClipboard, GM_info, unsafeWindow);
    } catch (e) { try { console.error('[' + M.name + ']', e); } catch (e2) {} }
  }
  if (M.runAt === 'document-idle') { setTimeout(run, 0); } else { run(); }
})();

"""#

    static let location = #"""
(function () {
  var C = __CFG__;
  try {
    // ---------- Géolocalisation ----------
    var seed = Math.floor((Math.abs(C.lat) * 1000 + Math.abs(C.lon) * 1000) * 7919) % 2147483647 || 1;
    function rnd() { seed = (seed * 48271) % 2147483647; return seed / 2147483647; }
    // Petit décalage fixe (~100 m) pour ne pas tomber pile sur le centre de la ville, puis micro-variations.
    var baseLat = C.lat + (rnd() - 0.5) * 0.002;
    var baseLon = C.lon + (rnd() - 0.5) * 0.003;
    function mkPos() {
      var lat = baseLat + (Math.random() - 0.5) * 0.00006;
      var lon = baseLon + (Math.random() - 0.5) * 0.00008;
      var acc = Math.round(18 + Math.random() * 30);
      var coords = {
        latitude: lat, longitude: lon, accuracy: acc,
        altitude: null, altitudeAccuracy: null, heading: null, speed: null
      };
      coords.toJSON = function () {
        return { latitude: lat, longitude: lon, accuracy: acc, altitude: null, altitudeAccuracy: null, heading: null, speed: null };
      };
      var pos = { coords: coords, timestamp: Date.now() };
      pos.toJSON = function () { return { coords: coords.toJSON(), timestamp: pos.timestamp }; };
      return pos;
    }
    var watchers = {};
    var wid = 0;
    var geoImpl = {
      getCurrentPosition: function (ok, err, opts) {
        if (typeof ok !== 'function') { throw new TypeError("Failed to execute 'getCurrentPosition' on 'Geolocation': 1 argument required"); }
        setTimeout(function () { try { ok(mkPos()); } catch (e) { setTimeout(function () { throw e; }, 0); } }, 60 + Math.random() * 220);
      },
      watchPosition: function (ok, err, opts) {
        if (typeof ok !== 'function') { throw new TypeError("Failed to execute 'watchPosition' on 'Geolocation': 1 argument required"); }
        var id = ++wid;
        function tick() { try { ok(mkPos()); } catch (e) { setTimeout(function () { throw e; }, 0); } }
        setTimeout(tick, 60 + Math.random() * 220);
        watchers[id] = setInterval(tick, 5000);
        return id;
      },
      clearWatch: function (id) {
        if (watchers[id]) { clearInterval(watchers[id]); delete watchers[id]; }
      }
    };
    var GP = (typeof Geolocation !== 'undefined' && Geolocation.prototype) ? Geolocation.prototype : null;
    var target = GP || navigator.geolocation;
    if (target) {
      ['getCurrentPosition', 'watchPosition', 'clearWatch'].forEach(function (n) {
        try { Object.defineProperty(target, n, { value: geoImpl[n], configurable: true, writable: true, enumerable: true }); } catch (e) {}
      });
    }
    // Permissions API : la position apparaît comme déjà autorisée.
    try {
      if (window.Permissions && Permissions.prototype && Permissions.prototype.query) {
        var origQuery = Permissions.prototype.query;
        Permissions.prototype.query = function (desc) {
          if (desc && desc.name === 'geolocation') {
            return Promise.resolve({ state: 'granted', name: 'geolocation', onchange: null,
              addEventListener: function () {}, removeEventListener: function () {}, dispatchEvent: function () { return true; } });
          }
          return origQuery.apply(this, arguments);
        };
      }
    } catch (e) {}

    // ---------- Fuseau horaire ----------
    if (C.tz) {
      var TZ = C.tz;
      var OrigDTF = Intl.DateTimeFormat;
      var okTZ = true;
      try { new OrigDTF('en-US', { timeZone: TZ }); } catch (e) { okTZ = false; }
      if (okTZ) {
        var DTF = function (locales, opts) {
          var o = {};
          if (opts) { for (var k in opts) { o[k] = opts[k]; } }
          if (!o.timeZone) { o.timeZone = TZ; }
          return new OrigDTF(locales, o);
        };
        DTF.prototype = OrigDTF.prototype;
        DTF.supportedLocalesOf = function () { return OrigDTF.supportedLocalesOf.apply(OrigDTF, arguments); };
        Intl.DateTimeFormat = DTF;

        var partsFmt = new OrigDTF('en-US', { timeZone: TZ, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric' });
        var origGTO = Date.prototype.getTimezoneOffset;
        Date.prototype.getTimezoneOffset = function () {
          var t = this.getTime();
          if (isNaN(t)) { return NaN; }
          var s = Math.floor(t / 1000) * 1000;
          var p = {};
          partsFmt.formatToParts(new Date(s)).forEach(function (x) { p[x.type] = parseInt(x.value, 10); });
          var asUTC = Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second);
          return Math.round((s - asUTC) / 60000) + 0;
        };
        ['toLocaleString', 'toLocaleDateString', 'toLocaleTimeString'].forEach(function (n) {
          var o = Date.prototype[n];
          Date.prototype[n] = function (l, opts) {
            var oo = {};
            if (opts) { for (var k in opts) { oo[k] = opts[k]; } }
            if (!oo.timeZone) { oo.timeZone = TZ; }
            if (l === undefined && C.lang) { l = C.lang; }
            return o.call(this, l, oo);
          };
        });
      }
    }

    // ---------- Langue du navigateur ----------
    if (C.lang) {
      var langs = Object.freeze((C.langs && C.langs.length ? C.langs : [C.lang]).slice());
      var NP = (typeof Navigator !== 'undefined' && Navigator.prototype) ? Navigator.prototype : navigator;
      try { Object.defineProperty(NP, 'language', { get: function () { return C.lang; }, configurable: true, enumerable: true }); } catch (e) {}
      try { Object.defineProperty(NP, 'languages', { get: function () { return langs; }, configurable: true, enumerable: true }); } catch (e) {}
    }
  } catch (e) {}
})();

"""#

}
