// Fichier généré par Scripts/gen_tsmp4.py — ne pas modifier à la main.
import Foundation

enum TSMP4Script {
    static let source = #"""
/* Convertisseur MPEG-TS (H.264 + AAC) -> MP4 classique (non fragmenté), sans réencodage.
   Utilisation : tsInit(), puis tsPush(base64) pour chaque segment (renvoie les octets à ajouter dans « mdat »),
   puis tsFinish(base) qui renvoie la boîte « moov » (base = position du premier octet de données dans le fichier). */
var __B = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
var __R = (function () { var r = new Uint8Array(256), i; for (i = 0; i < 256; i++) { r[i] = 255; } for (i = 0; i < 64; i++) { r[__B.charCodeAt(i)] = i; } return r; })();
function fromB64(s) {
  var n = s.length, pad = 0;
  if (n > 0 && s.charCodeAt(n - 1) === 61) { pad++; }
  if (n > 1 && s.charCodeAt(n - 2) === 61) { pad++; }
  var out = new Uint8Array((n / 4) * 3 - pad), o = 0, i;
  for (i = 0; i < n; i += 4) {
    var a = __R[s.charCodeAt(i)], b = __R[s.charCodeAt(i + 1)], c = __R[s.charCodeAt(i + 2)], d = __R[s.charCodeAt(i + 3)];
    var v = (a << 18) | (b << 12) | ((c & 63) << 6) | (d & 63);
    if (o < out.length) { out[o++] = (v >> 16) & 255; }
    if (o < out.length) { out[o++] = (v >> 8) & 255; }
    if (o < out.length) { out[o++] = v & 255; }
  }
  return out;
}
function toB64(u8) {
  var n = u8.length, parts = [], chunk = [], i;
  for (i = 0; i < n; i += 3) {
    var a = u8[i], b = i + 1 < n ? u8[i + 1] : 0, c = i + 2 < n ? u8[i + 2] : 0;
    var v = (a << 16) | (b << 8) | c;
    chunk.push(__B.charAt((v >> 18) & 63), __B.charAt((v >> 12) & 63),
               i + 1 < n ? __B.charAt((v >> 6) & 63) : '=', i + 2 < n ? __B.charAt(v & 63) : '=');
    if (chunk.length >= 16384) { parts.push(chunk.join('')); chunk = []; }
  }
  parts.push(chunk.join(''));
  return parts.join('');
}
function concatList(list, total) {
  var out = new Uint8Array(total), off = 0, i;
  for (i = 0; i < list.length; i++) { out.set(list[i], off); off += list[i].length; }
  return out;
}

var TS = null;
var WRAP = 8589934592;      /* 2^33 */
var HALF = 4294967296;      /* 2^32 */
var SR = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350];

function tsInit() {
  TS = {
    pmtPid: -1, vPid: -1, aPid: -1, vType: 0, aType: 0, unsupported: '',
    sps: null, pps: null, width: 0, height: 0, profile: 0, compat: 0, level: 0, chroma: 1, bitDepth: 8,
    aObj: 0, aFreq: 0, aChan: 0, aRate: 0,
    vSizes: [], vDts: [], vCto: [], vKey: [], vChunks: [],
    aSizes: [], aChunks: [], aCount: 0,
    dataLen: 0, offset: null, vWrap: 0, prevRawDts: null, lastDts: 0, lastDur: 3000,
    audioStart: null, segCount: 0, vFirstCto: null
  };
  return 'ok';
}

function readPts(d, p) {
  return (d[p] & 0x0e) * 536870912 + d[p + 1] * 4194304 + (d[p + 2] & 0xfe) * 16384 + d[p + 3] * 128 + (d[p + 4] & 0xfe) / 2;
}

function splitNals(d) {
  var nals = [], n = d.length, i = 0, s = -1, j;
  while (i < n) {
    j = d.indexOf(1, i);
    if (j < 0) { break; }
    if (j >= 2 && d[j - 1] === 0 && d[j - 2] === 0) {
      if (s >= 0) {
        var e = j - 2;
        while (e > s && d[e - 1] === 0) { e--; }
        if (e > s) { nals.push(d.subarray(s, e)); }
      }
      s = j + 1;
    }
    i = j + 1;
  }
  if (s >= 0 && s < n) {
    var e2 = n;
    while (e2 > s && d[e2 - 1] === 0) { e2--; }
    if (e2 > s) { nals.push(d.subarray(s, e2)); }
  }
  return nals;
}

/* ---- Lecture de la SPS H.264 (dimensions, profil) ---- */
function unescapeRbsp(u8) {
  var out = [], i, z = 0;
  for (i = 0; i < u8.length; i++) {
    if (z >= 2 && u8[i] === 3) { z = 0; continue; }
    out.push(u8[i]);
    z = u8[i] === 0 ? z + 1 : 0;
  }
  return out;
}
function BitReader(a) { this.a = a; this.p = 0; }
BitReader.prototype.bit = function () { var v = (this.a[this.p >> 3] >> (7 - (this.p & 7))) & 1; this.p++; return v; };
BitReader.prototype.bits = function (n) { var v = 0, i; for (i = 0; i < n; i++) { v = v * 2 + this.bit(); } return v; };
BitReader.prototype.ue = function () {
  var z = 0;
  while (this.bit() === 0 && z < 32) { z++; }
  return z === 0 ? 0 : Math.pow(2, z) - 1 + this.bits(z);
};
BitReader.prototype.se = function () { var k = this.ue(); return (k & 1) ? (k + 1) / 2 : -(k / 2); };
function skipScaling(br, n) {
  var last = 8, next = 8, j;
  for (j = 0; j < n; j++) {
    if (next !== 0) { next = (last + br.se() + 256) % 256; }
    last = next === 0 ? last : next;
  }
}
function parseSps(sps) {
  var a = unescapeRbsp(sps.subarray(1));
  var br = new BitReader(a);
  var r = { profile: a[0], compat: a[1], level: a[2], chroma: 1, bitDepth: 8, width: 0, height: 0 };
  br.p = 24;
  br.ue();
  if ([100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134].indexOf(r.profile) >= 0) {
    r.chroma = br.ue();
    if (r.chroma === 3) { br.bit(); }
    r.bitDepth = br.ue() + 8;
    br.ue(); br.bit();
    if (br.bit()) {
      var cnt = r.chroma !== 3 ? 8 : 12, k;
      for (k = 0; k < cnt; k++) { if (br.bit()) { skipScaling(br, k < 6 ? 16 : 64); } }
    }
  }
  br.ue();
  var poc = br.ue();
  if (poc === 0) { br.ue(); }
  else if (poc === 1) { br.bit(); br.se(); br.se(); var m = br.ue(), q; for (q = 0; q < m; q++) { br.se(); } }
  br.ue(); br.bit();
  var w = br.ue() + 1, h = br.ue() + 1;
  var fmo = br.bit();
  if (!fmo) { br.bit(); }
  br.bit();
  var cl = 0, cr = 0, ct = 0, cb = 0;
  if (br.bit()) { cl = br.ue(); cr = br.ue(); ct = br.ue(); cb = br.ue(); }
  var cux = r.chroma === 0 ? 1 : 2, cuy = (r.chroma === 1 ? 2 : 1) * (2 - fmo);
  if (r.chroma === 0) { cuy = 2 - fmo; }
  if (r.chroma === 3) { cux = 1; cuy = 2 - fmo; }
  r.width = w * 16 - cux * (cl + cr);
  r.height = (2 - fmo) * h * 16 - cuy * (ct + cb);
  return r;
}

/* ---- Démultiplexage d'un segment TS ---- */
function demux(u8) {
  var bufs = {}, vPes = [], aPes = [], p = 0, n = u8.length;
  function flush(pid) {
    var b = bufs[pid];
    if (!b || !b.len) { return; }
    var data = concatList(b.chunks, b.len);
    bufs[pid] = { chunks: [], len: 0 };
    if (pid === TS.vPid) { vPes.push(data); } else if (pid === TS.aPid) { aPes.push(data); }
  }
  /* se caler sur le premier octet de synchronisation */
  while (p < n && !(u8[p] === 0x47 && (p + 188 >= n || u8[p + 188] === 0x47))) { p++; }
  for (; p + 188 <= n; p += 188) {
    if (u8[p] !== 0x47) {
      var q = p;
      while (q < n && !(u8[q] === 0x47 && (q + 188 >= n || u8[q + 188] === 0x47))) { q++; }
      p = q - 188;
      continue;
    }
    var pusi = (u8[p + 1] & 0x40) !== 0, pid = ((u8[p + 1] & 0x1f) << 8) | u8[p + 2], afc = (u8[p + 3] >> 4) & 3, off = p + 4;
    if (afc & 2) { off += 1 + u8[p + 4]; }
    if (!(afc & 1) || off >= p + 188) { continue; }
    var end = p + 188;
    if (pid === 0 && pusi) {
      var t = off + 1 + u8[off];
      var sl = ((u8[t + 1] & 15) << 8) | u8[t + 2], i;
      for (i = t + 8; i + 4 <= t + 3 + sl - 4 && i + 4 <= end; i += 4) {
        var prog = (u8[i] << 8) | u8[i + 1];
        if (prog !== 0) { TS.pmtPid = ((u8[i + 2] & 0x1f) << 8) | u8[i + 3]; break; }
      }
    } else if (pid === TS.pmtPid && pusi) {
      var t2 = off + 1 + u8[off];
      var sl2 = ((u8[t2 + 1] & 15) << 8) | u8[t2 + 2];
      var pil = ((u8[t2 + 10] & 15) << 8) | u8[t2 + 11];
      var k = t2 + 12 + pil, lim = Math.min(t2 + 3 + sl2 - 4, end);
      while (k + 5 <= lim) {
        var st = u8[k], spid = ((u8[k + 1] & 0x1f) << 8) | u8[k + 2], el = ((u8[k + 3] & 15) << 8) | u8[k + 4];
        if (st === 0x1b && TS.vPid < 0) { TS.vPid = spid; TS.vType = st; }
        else if (st === 0x24 || st === 0x01 || st === 0x02 || st === 0x10) { TS.unsupported = 'codec vidéo non pris en charge (type ' + st + ')'; }
        else if (st === 0x0f && TS.aPid < 0) { TS.aPid = spid; TS.aType = st; }
        k += 5 + el;
      }
    } else if (pid === TS.vPid || pid === TS.aPid) {
      if (pusi) { flush(pid); }
      if (!bufs[pid]) { bufs[pid] = { chunks: [], len: 0 }; }
      if (bufs[pid].len === 0 && !pusi) { continue; }
      bufs[pid].chunks.push(u8.subarray(off, end));
      bufs[pid].len += end - off;
    }
  }
  flush(TS.vPid); flush(TS.aPid);
  return { v: vPes, a: aPes };
}

function parsePes(d) {
  if (d.length < 9 || d[0] !== 0 || d[1] !== 0 || d[2] !== 1) { return null; }
  var flags = (d[7] >> 6) & 3, hl = d[8], pts = -1, dts = -1;
  if (flags & 2) { pts = readPts(d, 9); dts = pts; }
  if (flags === 3) { dts = readPts(d, 14); }
  return { pts: pts, dts: dts, payload: d.subarray(9 + hl) };
}

/* ---- Traitement d'un segment ---- */
function tsPush(b64) {
  try {
    if (!TS) { tsInit(); }
    var u8 = fromB64(b64);
    var dm = demux(u8);
    if (TS.unsupported) { return 'ERR:' + TS.unsupported; }
    if (TS.vPid < 0) { return 'ERR:aucune piste vidéo H.264 dans le flux'; }

    /* vidéo */
    var vs = [], i, j;
    for (i = 0; i < dm.v.length; i++) {
      var pes = parsePes(dm.v[i]);
      if (!pes || pes.pts < 0) { continue; }
      var nals = splitNals(pes.payload), keep = [], key = false, total = 0;
      for (j = 0; j < nals.length; j++) {
        var nt = nals[j][0] & 31;
        if (nt === 7) { if (!TS.sps) { TS.sps = new Uint8Array(nals[j]); } }
        else if (nt === 8) { if (!TS.pps) { TS.pps = new Uint8Array(nals[j]); } }
        else if (nt === 9 || nt === 6 || nt === 12) { continue; }
        else {
          if (nt === 5) { key = true; }
          keep.push(nals[j]); total += 4 + nals[j].length;
        }
      }
      if (!keep.length) { continue; }
      var buf = new Uint8Array(total), o = 0;
      for (j = 0; j < keep.length; j++) {
        var L = keep[j].length;
        buf[o] = (L >>> 24) & 255; buf[o + 1] = (L >>> 16) & 255; buf[o + 2] = (L >>> 8) & 255; buf[o + 3] = L & 255;
        buf.set(keep[j], o + 4); o += 4 + L;
      }
      var rdts = pes.dts + TS.vWrap;
      if (TS.prevRawDts !== null && rdts < TS.prevRawDts - HALF) { TS.vWrap += WRAP; rdts += WRAP; }
      var rpts = pes.pts + TS.vWrap;
      if (rpts < rdts - HALF) { rpts += WRAP; }
      TS.prevRawDts = rdts;
      vs.push({ dts: rdts, cto: rpts - rdts, data: buf, key: key });
    }
    if (!TS.width && TS.sps) {
      var info = parseSps(TS.sps);
      TS.width = info.width; TS.height = info.height; TS.profile = info.profile; TS.compat = info.compat;
      TS.level = info.level; TS.chroma = info.chroma; TS.bitDepth = info.bitDepth;
    }

    /* décalage de temps : continuité, ou recalage après une rupture d'horodatage */
    if (vs.length) {
      if (TS.offset === null) { TS.offset = -vs[0].dts; }
      else {
        var expected = TS.lastDts + TS.lastDur;
        var cand = vs[0].dts + TS.offset;
        if (Math.abs(cand - expected) > 90000) { TS.offset = expected - vs[0].dts; }
      }
    }

    /* audio */
    var frames = [], aTotal = 0, firstAudioPts = -1;
    var carry = null;
    for (i = 0; i < dm.a.length; i++) {
      var ap = parsePes(dm.a[i]);
      if (!ap) { continue; }
      if (firstAudioPts < 0 && ap.pts >= 0) { firstAudioPts = ap.pts + TS.vWrap; }
      var d = ap.payload;
      if (carry) { var m = new Uint8Array(carry.length + d.length); m.set(carry); m.set(d, carry.length); d = m; carry = null; }
      var p = 0, n = d.length;
      while (p + 7 <= n) {
        if (d[p] === 0xff && (d[p + 1] & 0xf0) === 0xf0) {
          var prot = d[p + 1] & 1, obj = ((d[p + 2] >> 6) & 3) + 1, fi = (d[p + 2] >> 2) & 15;
          var ch = ((d[p + 2] & 1) << 2) | (d[p + 3] >> 6);
          var len = ((d[p + 3] & 3) << 11) | (d[p + 4] << 3) | (d[p + 5] >> 5), hdr = prot ? 7 : 9;
          if (len < hdr || fi > 12) { p++; continue; }
          if (p + len > n) { break; }
          if (!TS.aRate) { TS.aObj = obj; TS.aFreq = fi; TS.aChan = ch; TS.aRate = SR[fi]; }
          frames.push(d.subarray(p + hdr, p + len)); aTotal += len - hdr;
          p += len;
        } else { p++; }
      }
      if (p < n) { carry = d.subarray(p); }
    }

    if (vs.length && TS.audioStart === null && frames.length && firstAudioPts >= 0) {
      TS.audioStart = firstAudioPts + TS.offset;
    }

    /* ordre des données : tranches d'une seconde, image puis son */
    var out = [], outLen = 0;
    var aTicks = TS.aRate ? 1024 * 90000 / TS.aRate : 0;
    var aBase = TS.audioStart === null ? 0 : TS.audioStart;
    function vSlice(k) { return Math.floor((vs[k].dts + TS.offset) / 90000); }
    function aSlice(k) { return Math.floor((aBase + (TS.aCount + k) * aTicks) / 90000); }
    var vi = 0, ai = 0, doAudio = TS.aRate > 0 && TS.audioStart !== null;
    while (vi < vs.length || (doAudio && ai < frames.length)) {
      var sv = vi < vs.length ? vSlice(vi) : Infinity, sa = (doAudio && ai < frames.length) ? aSlice(ai) : Infinity;
      var sl3 = Math.min(sv, sa);
      var cnt = 0, start = TS.dataLen;
      while (vi < vs.length && vSlice(vi) === sl3) {
        out.push(vs[vi].data); outLen += vs[vi].data.length; TS.dataLen += vs[vi].data.length;
        TS.vSizes.push(vs[vi].data.length); TS.vDts.push(vs[vi].dts + TS.offset); TS.vCto.push(vs[vi].cto); TS.vKey.push(vs[vi].key);
        if (TS.vFirstCto === null) { TS.vFirstCto = vs[vi].cto; }
        cnt++; vi++;
      }
      if (cnt) { TS.vChunks.push([start, cnt]); }
      cnt = 0; start = TS.dataLen;
      while (doAudio && ai < frames.length && aSlice(ai) === sl3) {
        out.push(frames[ai]); outLen += frames[ai].length; TS.dataLen += frames[ai].length;
        TS.aSizes.push(frames[ai].length);
        cnt++; ai++;
      }
      if (cnt) { TS.aChunks.push([start, cnt]); }
    }
    if (doAudio) { TS.aCount += frames.length; }
    if (vs.length) {
      var last = vs.length - 1;
      TS.lastDts = vs[last].dts + TS.offset;
      if (vs.length > 1) { TS.lastDur = Math.max(1, vs[last].dts - vs[last - 1].dts); }
    }
    return toB64(concatList(out, outLen));
  } catch (e) { return 'ERR:' + String(e); }
}

/* ---- Construction du MP4 ---- */
function u32(v) { return [(v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255]; }
function u16(v) { return [(v >> 8) & 255, v & 255]; }
function str4(s) { return [s.charCodeAt(0), s.charCodeAt(1), s.charCodeAt(2), s.charCodeAt(3)]; }
function box(type) {
  var parts = [], total = 8, i, k;
  for (i = 1; i < arguments.length; i++) {
    var a = arguments[i];
    if (!(a instanceof Uint8Array)) { a = new Uint8Array(a); }
    parts.push(a); total += a.length;
  }
  var out = new Uint8Array(total);
  out.set(u32(total), 0); out.set(str4(type), 4);
  var o = 8;
  for (k = 0; k < parts.length; k++) { out.set(parts[k], o); o += parts[k].length; }
  return out;
}
function fullbox(type, version, flags) {
  var rest = Array.prototype.slice.call(arguments, 3);
  return box.apply(null, [type, [version, (flags >> 16) & 255, (flags >> 8) & 255, flags & 255]].concat(rest));
}
function zeros(n) { return new Uint8Array(n); }
var MATRIX = [].concat(u32(0x10000), u32(0), u32(0), u32(0), u32(0x10000), u32(0), u32(0), u32(0), u32(0x40000000));

function tsHeader() {
  return box('ftyp', str4('isom'), u32(512), str4('isom'), str4('iso2'), str4('avc1'), str4('mp41'));
}

function rle(values) {
  var out = [], i = 0;
  while (i < values.length) {
    var j = i;
    while (j < values.length && values[j] === values[i]) { j++; }
    out.push([j - i, values[i]]); i = j;
  }
  return out;
}

/* Tables : on fabrique directement les octets (pas d'apply() avec des dizaines de milliers d'arguments). */
function wordTable(type, version, words) {
  var n = words.length, out = new Uint8Array(4 + n * 4), i, v;
  out[0] = version;
  for (i = 0; i < n; i++) {
    v = words[i];
    if (v < 0) { v += 4294967296; }
    out[4 + i * 4] = (v >>> 24) & 255; out[5 + i * 4] = (v >>> 16) & 255; out[6 + i * 4] = (v >>> 8) & 255; out[7 + i * 4] = v & 255;
  }
  return box(type, out);
}

function stscFor(chunks) {
  var counts = [], i;
  for (i = 0; i < chunks.length; i++) { counts.push(chunks[i][1]); }
  var r = rle(counts), words = [r.length], first = 1;
  for (i = 0; i < r.length; i++) { words.push(first, r[i][1], 1); first += r[i][0]; }
  return wordTable('stsc', 0, words);
}

function stcoFor(chunks, base) {
  var words = [chunks.length], i;
  for (i = 0; i < chunks.length; i++) { words.push(base + chunks[i][0]); }
  return wordTable('stco', 0, words);
}

function stszFor(sizes) {
  var words = [0, sizes.length], i;
  for (i = 0; i < sizes.length; i++) { words.push(sizes[i]); }
  return wordTable('stsz', 0, words);
}

function trakBox(id, kind, timescale, durMedia, durMovieMs, tkhdExtra, stbl, edits) {
  var tkhd = fullbox('tkhd', 0, 3, u32(0), u32(0), u32(id), u32(0), u32(durMovieMs), zeros(8), u16(0), u16(0),
    u16(kind === 'soun' ? 0x0100 : 0), u16(0), MATRIX, tkhdExtra);
  var elstEntries = [], i;
  for (i = 0; i < edits.length; i++) { elstEntries.push(u32(edits[i][0]), u32(edits[i][1] < 0 ? 0xFFFFFFFF : edits[i][1]), u16(1), u16(0)); }
  var edts = box('edts', fullbox.apply(null, ['elst', 0, 0, u32(edits.length)].concat(elstEntries)));
  var mdhd = fullbox('mdhd', 0, 0, u32(0), u32(0), u32(timescale), u32(durMedia), u16(0x55c4), u16(0));
  var hdlr = fullbox('hdlr', 0, 0, u32(0), str4(kind), zeros(12), [0]);
  var mhd = kind === 'vide' ? fullbox('vmhd', 0, 1, zeros(8)) : fullbox('smhd', 0, 0, zeros(4));
  var dinf = box('dinf', fullbox('dref', 0, 0, u32(1), fullbox('url ', 0, 1)));
  var minf = box('minf', mhd, dinf, stbl);
  return box('trak', tkhd, edts, box('mdia', mdhd, hdlr, minf));
}

function tsFinish(base) {
  try {
    if (!TS || !TS.vSizes.length) { return 'ERR:aucune image vidéo trouvée'; }
    if (!TS.sps || !TS.pps || !TS.width) { return 'ERR:paramètres vidéo (SPS/PPS) introuvables'; }
    var nV = TS.vSizes.length, i;
    /* durées des images */
    var durs = [], ctos = [], neg = false;
    for (i = 0; i < nV; i++) {
      var d = i + 1 < nV ? TS.vDts[i + 1] - TS.vDts[i] : (nV > 1 ? durs[i - 1] : 3000);
      if (d < 1) { d = 1; }
      durs.push(Math.round(d));
      ctos.push(Math.round(TS.vCto[i]));
      if (TS.vCto[i] < 0) { neg = true; }
    }
    var vDur = 0;
    for (i = 0; i < nV; i++) { vDur += durs[i]; }
    var cto0 = ctos[0] > 0 ? ctos[0] : 0;
    /* stsd vidéo */
    var sps = TS.sps, pps = TS.pps, avcc = [1, TS.profile, TS.compat, TS.level, 0xff, 0xe1].concat(u16(sps.length), Array.prototype.slice.call(sps), [1], u16(pps.length), Array.prototype.slice.call(pps));
    if ([100, 110, 122, 144].indexOf(TS.profile) >= 0) { avcc = avcc.concat([0xfc | TS.chroma, 0xf8 | (TS.bitDepth - 8), 0xf8 | (TS.bitDepth - 8), 0]); }
    var avc1 = box('avc1', zeros(6), u16(1), zeros(16), u16(TS.width), u16(TS.height), u32(0x00480000), u32(0x00480000), u32(0), u16(1), zeros(32), u16(0x18), u16(0xffff), box('avcC', avcc));
    var rd = rle(durs), wd = [rd.length], k;
    for (k = 0; k < rd.length; k++) { wd.push(rd[k][0], rd[k][1]); }
    var sttsV = wordTable('stts', 0, wd);
    var cttsV = null;
    var cr = rle(ctos), anyCto = cr.length > 1 || cr[0][1] !== 0;
    if (anyCto) {
      var wc = [cr.length];
      for (k = 0; k < cr.length; k++) { wc.push(cr[k][0], cr[k][1]); }
      cttsV = wordTable('ctts', neg ? 1 : 0, wc);
    }
    var wk = [0];
    for (i = 0; i < nV; i++) { if (TS.vKey[i]) { wk.push(i + 1); } }
    wk[0] = wk.length - 1;
    var stssV = wordTable('stss', 0, wk);
    var stblV = box.apply(null, ['stbl', fullbox('stsd', 0, 0, u32(1), avc1), sttsV].concat(cttsV ? [cttsV] : [], [stssV, stscFor(TS.vChunks), stszFor(TS.vSizes), stcoFor(TS.vChunks, base)]));
    var vDurMs = Math.round((vDur - cto0) / 90);
    var vEdit = [[vDurMs, cto0]];
    var tracks = [trakBox(1, 'vide', 90000, vDur, vDurMs, [].concat(u32(TS.width * 65536), u32(TS.height * 65536)), stblV, vEdit)];
    var movieMs = vDurMs, aInfo = 'sans son';

    /* audio */
    var nA = TS.aSizes.length;
    if (nA && TS.aRate && TS.audioStart !== null) {
      var asc = [(TS.aObj << 3) | (TS.aFreq >> 1), ((TS.aFreq & 1) << 7) | (TS.aChan << 3)];
      var esds = fullbox('esds', 0, 0, [3, 25, 0, 0, 0, 4, 17, 0x40, 0x15, 0, 0, 0], u32(0), u32(0), [5, 2], asc, [6, 1, 2]);
      var mp4a = box('mp4a', zeros(6), u16(1), zeros(8), u16(TS.aChan || 2), u16(16), u16(0), u16(0), u16(TS.aRate), u16(0), esds);
      var aDur = nA * 1024;
      var sttsA = fullbox('stts', 0, 0, u32(1), u32(nA), u32(1024));
      var stblA = box('stbl', fullbox('stsd', 0, 0, u32(1), mp4a), sttsA, stscFor(TS.aChunks), stszFor(TS.aSizes), stcoFor(TS.aChunks, base));
      var aDurMs = Math.round(aDur * 1000 / TS.aRate);
      var delta = TS.audioStart - cto0;   /* en 1/90000 s */
      var aEdit;
      if (delta >= 0) { aEdit = delta > 90 ? [[Math.round(delta / 90), -1], [aDurMs, 0]] : [[aDurMs, 0]]; }
      else { var skip = Math.round(-delta * TS.aRate / 90000); aEdit = [[Math.max(1, aDurMs - Math.round(-delta / 90)), skip]]; }
      tracks.push(trakBox(2, 'soun', TS.aRate, aDur, aDurMs, [0, 0, 0, 0, 0, 0, 0, 0], stblA, aEdit));
      aInfo = 'AAC ' + TS.aRate + ' Hz, ' + aDurMs / 1000 + ' s';
      movieMs = Math.max(movieMs, aDurMs + (delta > 0 ? Math.round(delta / 90) : 0));
    }
    var mvhd = fullbox('mvhd', 0, 0, u32(0), u32(0), u32(1000), u32(movieMs), u32(0x10000), u16(0x0100), zeros(10), MATRIX, zeros(24), u32(3));
    var moov = box.apply(null, ['moov', mvhd].concat(tracks));
    TS.info = 'H.264 ' + TS.width + 'x' + TS.height + ', ' + nV + ' images, ' + (vDurMs / 1000) + ' s ; ' + aInfo;
    return toB64(moov);
  } catch (e) { return 'ERR:' + String(e); }
}
function tsInfo() { return TS && TS.info ? TS.info : ''; }
function tsHeaderB64() { return toB64(tsHeader()); }

"""#
}
