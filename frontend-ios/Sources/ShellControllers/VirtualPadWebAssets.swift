import Foundation

/// The offline H5 phone gamepad served on the HTTP port (VirtualPadServer), with the WebSocket control channel on
/// `webSocketPort`. One self-contained page: no CDN, no web font, no external image. Two landscape layouts (standard
/// Switch Pro and a simplified grip Joy-Con for party games), multi-touch through Pointer Events with per-pointer
/// capture, floating-origin sticks with a soft radial deadzone, 0 ms button sends, 60 Hz coalesced stick sends,
/// 1 s ping heartbeat with RTT, exponential reconnect, optional `?pin=XXXX` auto-join, vibration and a fullscreen /
/// orientation-lock / wake-lock request. The wire format is VirtualPadProtocol's (VirtualPadProtocol.swift).
public enum VirtualPadWebAssets {
    public static let pageTemplate: String = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,minimum-scale=1,user-scalable=no,viewport-fit=cover">
<meta name="theme-color" content="#0b0b0e">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="format-detection" content="telephone=no">
<title>NX2Apple 手机手柄</title>
<style>
:root{color-scheme:dark;--bg:#0b0b0e;--panel:#15151b;--line:rgba(255,255,255,.16);--ink:#fff7e6;--muted:#9aa0a8;--accent:#ffd98a;--ok:#69db7c;--warn:#ffd43b;--bad:#ff6b6b}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{margin:0;height:100%;background:var(--bg);color:var(--ink);font:14px/1.35 system-ui,-apple-system,"PingFang SC","Noto Sans CJK SC","Microsoft YaHei",sans-serif;overflow:hidden;overscroll-behavior:none;touch-action:none;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none}
body{display:flex;flex-direction:column;height:100dvh;height:100vh;height:100dvh}
button{font:inherit;color:inherit}
#bar{flex:none;display:flex;align-items:center;gap:6px;padding:calc(env(safe-area-inset-top) + 4px) calc(env(safe-area-inset-right) + 8px) 4px calc(env(safe-area-inset-left) + 8px);background:linear-gradient(#101015,#0b0b0e);border-bottom:1px solid rgba(255,255,255,.07);white-space:nowrap;overflow-x:auto;scrollbar-width:none;z-index:30}
#bar::-webkit-scrollbar{display:none}
.badge{display:inline-flex;align-items:center;justify-content:center;min-width:40px;height:26px;padding:0 8px;border-radius:8px;font-weight:800;font-size:13px;letter-spacing:.5px;background:#2a2a33;color:#fff;flex:none}
.conn{font-size:12px;font-weight:600;color:var(--muted);flex:none}
.conn.ok{color:var(--ok)} .conn.warn{color:var(--warn)} .conn.bad{color:var(--bad)}
.rtt{font-size:12px;color:var(--muted);min-width:52px;font-variant-numeric:tabular-nums;flex:none}
.grow{flex:1 1 auto;min-width:4px}
.chip{flex:none;height:28px;padding:0 10px;border-radius:9px;border:1px solid var(--line);background:rgba(255,255,255,.06);color:var(--ink);font-size:12px;font-weight:600;touch-action:manipulation}
.chip.on{background:var(--accent);color:#16120a;border-color:var(--accent)}
.chip.danger{color:#ffb3b3;border-color:rgba(255,107,107,.45)}
#banner{position:fixed;left:50%;top:calc(env(safe-area-inset-top) + 50px);transform:translateX(-50%);z-index:40;background:rgba(120,28,28,.94);border:1px solid rgba(255,107,107,.6);color:#ffe3e3;padding:7px 14px;border-radius:999px;font-size:12px;font-weight:600;max-width:92vw;text-align:center;box-shadow:0 8px 24px rgba(0,0,0,.45)}
#banner.warn{background:rgba(96,72,10,.94);border-color:rgba(255,212,59,.55);color:#fff3bf}
.hidden{display:none !important}
#stage{position:relative;flex:1 1 auto;min-height:0;--s:clamp(96px,28vmin,176px);--f:clamp(132px,37vmin,224px);--sz:calc(var(--s) * var(--k,1));--fz:calc(var(--f) * var(--k,1));--op:.82;--k:1;touch-action:none;overflow:hidden}
#stage[data-layout="joycon"]{--sz:calc(var(--s) * var(--k,1) * 1.5);--fz:calc(var(--f) * var(--k,1) * 1.22)}
.key{position:relative;appearance:none;-webkit-appearance:none;border:1.5px solid var(--line);background:rgba(255,255,255,.10);color:var(--ink);font-weight:800;display:flex;align-items:center;justify-content:center;padding:0;margin:0;border-radius:50%;touch-action:none;opacity:var(--op);transition:transform .04s linear,background .04s linear;outline:none;user-select:none;-webkit-user-select:none;pointer-events:auto;z-index:2}
.key.on{background:var(--accent);color:#15110a;border-color:#fff;opacity:1;transform:scale(.93);box-shadow:0 0 18px rgba(255,217,138,.5)}
.shoulders{position:absolute;top:6px;display:flex;gap:6px;z-index:4}
.shoulders.left{left:max(8px,env(safe-area-inset-left))}
.shoulders.right{right:max(8px,env(safe-area-inset-right))}
.sh{width:clamp(50px,8.6vmin,84px);height:clamp(32px,6.2vmin,44px);border-radius:12px;font-size:clamp(12px,2.7vmin,16px)}
.sh.click{width:clamp(38px,6.4vmin,54px);height:clamp(26px,5vmin,34px);border-radius:10px;font-size:clamp(10px,2.2vmin,12px);opacity:calc(var(--op) * .85)}
.syskeys{position:absolute;top:8px;left:50%;transform:translateX(-50%);display:flex;gap:14px;z-index:4}
.pill{width:clamp(42px,7vmin,60px);height:clamp(24px,4.6vmin,30px);border-radius:999px;font-size:clamp(13px,3vmin,18px)}
.stick-zone{position:absolute;width:var(--sz);height:var(--sz);border-radius:50%;touch-action:none;z-index:2}
.stick-base{position:absolute;inset:0;border-radius:50%;background:radial-gradient(circle at 50% 42%,rgba(255,255,255,.10),rgba(255,255,255,.03) 62%,rgba(0,0,0,.25));border:2px solid rgba(255,255,255,.18);opacity:var(--op);box-shadow:inset 0 0 0 1px rgba(0,0,0,.35)}
.stick-base::before{content:"";position:absolute;inset:23%;border-radius:50%;border:1px dashed rgba(255,255,255,.16);pointer-events:none}
.stick-knob{position:absolute;left:50%;top:50%;width:44%;height:44%;margin:-22% 0 0 -22%;border-radius:50%;background:radial-gradient(circle at 38% 32%,#fff8e3,#e7cf9f 70%,#b99a62);box-shadow:0 4px 12px rgba(0,0,0,.45),inset 0 0 0 2px rgba(255,255,255,.35);will-change:transform;pointer-events:none}
.stick-zone.on .stick-base{border-color:rgba(255,217,138,.7)}
#stickL{left:max(10px,calc(env(safe-area-inset-left) + 4px));bottom:max(8px,calc(env(safe-area-inset-bottom) + 4px))}
#stickR{right:calc(var(--fz) + max(10px,2.4vw));bottom:max(11px,calc(env(safe-area-inset-bottom) + 8px))}
#stage[data-layout="joycon"] #stickL{left:max(14px,calc(env(safe-area-inset-left) + 8px));bottom:max(14px,calc(env(safe-area-inset-bottom) + 10px))}
.dpad{position:absolute;left:calc(var(--sz) + max(12px,3.2vw));bottom:max(9px,calc(env(safe-area-inset-bottom) + 4px));width:calc(var(--sz) * .95);height:calc(var(--sz) * .95);z-index:2}
.dpad::after{content:"";position:absolute;left:37%;top:37%;width:26%;height:26%;border-radius:10px;background:rgba(255,255,255,.05);pointer-events:none}
.dpad .key{position:absolute;width:35%;height:35%;border-radius:13px;font-size:clamp(10px,2.2vmin,13px)}
.dpad .up{left:32.5%;top:0} .dpad .down{left:32.5%;bottom:0} .dpad .left{left:0;top:32.5%} .dpad .right{right:0;top:32.5%}
.faces{position:absolute;right:max(8px,calc(env(safe-area-inset-right) + 4px));bottom:max(8px,calc(env(safe-area-inset-bottom) + 4px));width:var(--fz);height:var(--fz);z-index:2}
#stage[data-layout="joycon"] .faces{right:max(18px,calc(env(safe-area-inset-right) + 10px));bottom:max(14px,calc(env(safe-area-inset-bottom) + 10px))}
.face{position:absolute;width:36%;height:36%;font-size:calc(var(--fz) * .17);border-width:2px}
.face.pos-top{left:32%;top:0;--pc:#63b3ff} .face.pos-right{right:0;top:32%;--pc:#ff8787}
.face.pos-bottom{left:32%;bottom:0;--pc:#ffd43b} .face.pos-left{left:0;top:32%;--pc:#8ce99a}
[data-labels="positions"] .face .lt{display:none}
[data-labels="positions"] .face{color:var(--pc);border-color:var(--pc);background:rgba(255,255,255,.06)}
[data-labels="positions"] .face::before{content:attr(data-pos);font-size:.92em;line-height:1}
[data-labels="positions"] .face.on{background:var(--pc);color:#111;border-color:#fff}
#stage[data-layout="joycon"] .dpad,#stage[data-layout="joycon"] #stickR,#stage[data-layout="joycon"] .zl,#stage[data-layout="joycon"] .zr,#stage[data-layout="joycon"] .click{display:none}
#stage[data-layout="joycon"] #stickR{display:none}
.gate{position:fixed;inset:0;z-index:70;display:flex;align-items:center;justify-content:center;background:rgba(5,5,8,.82);padding:16px}
.gate-card{width:min(360px,92vw);background:var(--panel);border:1px solid var(--line);border-radius:20px;padding:20px 18px;display:flex;flex-direction:column;gap:12px;box-shadow:0 20px 60px rgba(0,0,0,.6);text-align:center}
.gate-title{font-size:18px;font-weight:800}
.gate-msg{font-size:13px;color:var(--muted);line-height:1.5}
#pinInput{width:100%;height:52px;border-radius:14px;border:1px solid var(--line);background:#0f0f14;color:var(--ink);font-size:28px;font-weight:800;letter-spacing:12px;text-align:center;padding:0 0 0 12px;outline:none;touch-action:manipulation;user-select:text;-webkit-user-select:text}
.primary{height:46px;border-radius:14px;border:0;background:var(--accent);color:#17120a;font-weight:800;font-size:15px}
.ghost{height:42px;border-radius:14px;border:1px solid var(--line);background:transparent;color:var(--ink);font-weight:700;font-size:14px}
.tune{position:fixed;top:calc(env(safe-area-inset-top) + 46px);right:10px;z-index:50;width:min(260px,82vw);background:var(--panel);border:1px solid var(--line);border-radius:16px;padding:12px 14px;display:flex;flex-direction:column;gap:10px;box-shadow:0 16px 40px rgba(0,0,0,.55);touch-action:auto}
.tune label{display:flex;flex-direction:column;gap:6px;font-size:12px;color:var(--muted)}
.tune input[type=range]{width:100%;accent-color:var(--accent);touch-action:auto;height:26px}
.tune-row{display:flex;gap:8px;align-items:center;justify-content:space-between}
#rotate{display:none;position:fixed;inset:0;z-index:80;background:rgba(8,8,11,.96);flex-direction:column;align-items:center;justify-content:center;gap:10px;text-align:center;padding:24px}
#rotate .rot-ico{font-size:54px;line-height:1;animation:spin 2.2s ease-in-out infinite}
#rotate small{color:var(--muted)}
@keyframes spin{0%,100%{transform:rotate(0) scale(1)}45%{transform:rotate(90deg) scale(1.08)}70%{transform:rotate(90deg) scale(1.08)}}
@media (orientation:portrait){#rotate{display:flex}}
@media (max-height:330px){#bar{height:38px;padding-top:calc(env(safe-area-inset-top) + 2px);padding-bottom:2px}.chip{height:24px;padding:0 8px;font-size:11px}.badge{height:22px;min-width:34px}}
</style>
</head>
<body>
<header id="bar">
  <span id="slotBadge" class="badge">P–</span>
  <span id="conn" class="conn">连接中…</span>
  <span id="rtt" class="rtt">-- ms</span>
  <span class="grow"></span>
  <button id="btnLayout" class="chip" type="button">标准 Pro</button>
  <button id="btnLabels" class="chip" type="button">字母</button>
  <button id="btnFull" class="chip" type="button">全屏锁定</button>
  <button id="btnVib" class="chip on" type="button">震动</button>
  <button id="btnTune" class="chip" type="button">调节</button>
  <button id="btnDisc" class="chip danger" type="button">断开</button>
</header>
<div id="banner" class="banner hidden"></div>
<main id="stage" data-layout="pro" data-labels="letters">
  <div class="shoulders left">
    <button class="key sh zl" type="button" data-bit="256" data-name="ZL"><span>ZL</span></button>
    <button class="key sh" type="button" data-bit="64" data-name="L"><span class="lt">L</span></button>
    <button class="key sh click" type="button" data-bit="16" data-name="LS"><span>L3</span></button>
  </div>
  <div class="shoulders right">
    <button class="key sh click" type="button" data-bit="32" data-name="RS"><span>R3</span></button>
    <button class="key sh" type="button" data-bit="128" data-name="R"><span class="lt">R</span></button>
    <button class="key sh zr" type="button" data-bit="512" data-name="ZR"><span>ZR</span></button>
  </div>
  <div class="syskeys">
    <button class="key pill" type="button" data-bit="2048" data-name="Minus"><span>−</span></button>
    <button class="key pill" type="button" data-bit="1024" data-name="Plus"><span>+</span></button>
  </div>
  <div class="stick-zone" id="stickL" aria-label="左摇杆"><div class="stick-base"></div><div class="stick-knob"></div></div>
  <div class="dpad" id="dpad" aria-label="方向键">
    <button class="key d up" type="button" data-bit="8192" data-name="Up"><span>▲</span></button>
    <button class="key d left" type="button" data-bit="4096" data-name="Left"><span>◀</span></button>
    <button class="key d right" type="button" data-bit="16384" data-name="Right"><span>▶</span></button>
    <button class="key d down" type="button" data-bit="32768" data-name="Down"><span>▼</span></button>
  </div>
  <div class="stick-zone" id="stickR" aria-label="右摇杆"><div class="stick-base"></div><div class="stick-knob"></div></div>
  <div class="faces" id="faces" aria-label="ABXY">
    <button class="key face pos-top" type="button" data-bit="4" data-name="X" data-pos="▲"><span class="lt">X</span></button>
    <button class="key face pos-right" type="button" data-bit="1" data-name="A" data-pos="▶"><span class="lt">A</span></button>
    <button class="key face pos-bottom" type="button" data-bit="2" data-name="B" data-pos="▼"><span class="lt">B</span></button>
    <button class="key face pos-left" type="button" data-bit="8" data-name="Y" data-pos="◀"><span class="lt">Y</span></button>
  </div>
</main>
<div id="tune" class="tune hidden">
  <div class="tune-row"><strong>手柄调节</strong><button id="tuneClose" class="chip" type="button">完成</button></div>
  <label>按键透明度 <span id="opVal">82%</span><input id="optOpacity" type="range" min="30" max="100" step="1" value="82"></label>
  <label>整体缩放 <span id="scVal">100%</span><input id="optScale" type="range" min="80" max="130" step="5" value="100"></label>
</div>
<div id="gate" class="gate hidden">
  <div class="gate-card">
    <div id="gateTitle" class="gate-title">加入房间</div>
    <div id="gateMsg" class="gate-msg"></div>
    <input id="pinInput" class="hidden" inputmode="numeric" pattern="[0-9]*" maxlength="4" autocomplete="off" placeholder="••••" aria-label="4 位 PIN 码">
    <button id="gateJoin" class="primary hidden" type="button">加入房间</button>
    <button id="gateRetry" class="ghost hidden" type="button">重新连接</button>
  </div>
</div>
<div id="rotate"><div class="rot-ico">⟳</div><div>请横持手机</div><small>旋转为横屏后继续操作</small></div>
<script>
(function () {
  'use strict';
  var WS_PORT = __WS_PORT__;
  var SLOT_COLORS = ['#ff6b6b', '#ffa94d', '#ffd43b', '#69db7c', '#38d9a9', '#4dabf7', '#9775fa', '#f783ac'];
  var CFG_KEY = 'nx2apple.pad.cfg';
  var NAME_KEY = 'nx2apple.pad.name';
  var $ = function (s) { return document.querySelector(s); };
  var stage = $('#stage');
  var badge = $('#slotBadge');
  var connEl = $('#conn');
  var rttEl = $('#rtt');
  var banner = $('#banner');
  var gate = $('#gate'), gateTitle = $('#gateTitle'), gateMsg = $('#gateMsg'), pinInput = $('#pinInput');
  var gateJoin = $('#gateJoin'), gateRetry = $('#gateRetry');
  var tune = $('#tune');

  // ---- settings (localStorage) ----
  var cfg = { layout: 'pro', labels: 'letters', opacity: 0.82, scale: 1, vib: true };
  try {
    var saved = JSON.parse(localStorage.getItem(CFG_KEY) || 'null');
    if (saved && typeof saved === 'object') {
      if (saved.layout === 'pro' || saved.layout === 'joycon') cfg.layout = saved.layout;
      if (saved.labels === 'letters' || saved.labels === 'positions') cfg.labels = saved.labels;
      if (typeof saved.opacity === 'number' && saved.opacity >= 0.3 && saved.opacity <= 1) cfg.opacity = saved.opacity;
      if (typeof saved.scale === 'number' && saved.scale >= 0.8 && saved.scale <= 1.3) cfg.scale = saved.scale;
      if (typeof saved.vib === 'boolean') cfg.vib = saved.vib;
    }
  } catch (e) {}
  function saveCfg() { try { localStorage.setItem(CFG_KEY, JSON.stringify(cfg)); } catch (e) {} }
  function applyCfg() {
    var joy = cfg.layout === 'joycon';
    stage.setAttribute('data-layout', joy ? 'joycon' : 'pro');
    stage.setAttribute('data-labels', cfg.labels === 'positions' ? 'positions' : 'letters');
    stage.style.setProperty('--op', String(cfg.opacity));
    stage.style.setProperty('--k', String(cfg.scale));
    var lts = document.querySelectorAll('.shoulders .sh .lt');
    for (var i = 0; i < lts.length; i++) {
      var el = lts[i];
      var name = el.parentNode.getAttribute('data-name') || '';
      el.textContent = joy ? ('S' + name) : name;
    }
    $('#btnLayout').textContent = joy ? 'Joy-Con' : '标准 Pro';
    $('#btnLabels').textContent = cfg.labels === 'positions' ? '位置' : '字母';
    $('#btnVib').classList.toggle('on', !!cfg.vib);
    $('#optOpacity').value = String(Math.round(cfg.opacity * 100));
    $('#optScale').value = String(Math.round(cfg.scale * 100));
    $('#opVal').textContent = Math.round(cfg.opacity * 100) + '%';
    $('#scVal').textContent = Math.round(cfg.scale * 100) + '%';
  }
  $('#btnLayout').addEventListener('click', function () { cfg.layout = cfg.layout === 'joycon' ? 'pro' : 'joycon'; saveCfg(); applyCfg(); });
  $('#btnLabels').addEventListener('click', function () { cfg.labels = cfg.labels === 'letters' ? 'positions' : 'letters'; saveCfg(); applyCfg(); });
  $('#btnVib').addEventListener('click', function () { cfg.vib = !cfg.vib; saveCfg(); applyCfg(); if (cfg.vib) vibrate(14); });
  $('#btnTune').addEventListener('click', function () { tune.classList.toggle('hidden'); });
  $('#tuneClose').addEventListener('click', function () { tune.classList.add('hidden'); });
  $('#optOpacity').addEventListener('input', function () { cfg.opacity = Math.max(0.3, Math.min(1, (parseInt(this.value, 10) || 82) / 100)); saveCfg(); applyCfg(); });
  $('#optScale').addEventListener('input', function () { cfg.scale = Math.max(0.8, Math.min(1.3, (parseInt(this.value, 10) || 100) / 100)); saveCfg(); applyCfg(); });
  function vibrate(ms) { if (!cfg.vib || !navigator.vibrate) return; try { navigator.vibrate(ms); } catch (e) {} }

  // ---- wire state ----
  var state = { buttons: 0, lx: 0, ly: 0, rx: 0, ry: 0 };
  function playerName() {
    var n = '';
    try { n = localStorage.getItem(NAME_KEY) || ''; } catch (e) {}
    if (!n) { n = 'Player ' + (1000 + Math.floor(Math.random() * 9000)); try { localStorage.setItem(NAME_KEY, n); } catch (e) {} }
    return n;
  }

  // ---- buttons: Pointer Events, per-pointer ownership by pointerId ----
  var pointers = new Map();   // pointerId -> { type: 'button', bit, el } | { type: 'stick', side }
  function recomputeButtons() {
    var mask = 0;
    pointers.forEach(function (p) { if (p.type === 'button') mask |= p.bit; });
    state.buttons = mask;
    return mask;
  }
  function buttonStillHeld(el) {
    var held = false;
    pointers.forEach(function (p) { if (p.type === 'button' && p.el === el) held = true; });
    return held;
  }
  function blurActive() {
    if (document.activeElement && document.activeElement !== document.body && document.activeElement.blur) {
      try { document.activeElement.blur(); } catch (e) {}
    }
  }
  var keyEls = document.querySelectorAll('[data-bit]');
  for (var ki = 0; ki < keyEls.length; ki++) {
    (function (el) {
      var bit = parseInt(el.getAttribute('data-bit'), 10) || 0;
      el.addEventListener('pointerdown', function (e) {
        if (e.button !== undefined && e.button !== 0) return;
        e.preventDefault(); e.stopPropagation();
        blurActive();
        if (pointers.has(e.pointerId)) return;
        try { el.setPointerCapture(e.pointerId); } catch (err) {}
        pointers.set(e.pointerId, { type: 'button', bit: bit, el: el });
        el.classList.add('on');
        vibrate(12);
        recomputeButtons();
        sendNow();
      });
      function release(e) {
        var rec = pointers.get(e.pointerId);
        if (!rec || rec.type !== 'button' || rec.el !== el) return;
        pointers.delete(e.pointerId);
        if (!buttonStillHeld(el)) el.classList.remove('on');
        recomputeButtons();
        sendNow();
      }
      el.addEventListener('pointerup', release);
      el.addEventListener('pointercancel', release);
      el.addEventListener('lostpointercapture', release);
      el.addEventListener('contextmenu', function (e) { e.preventDefault(); });
    })(keyEls[ki]);
  }

  // ---- sticks: floating origin, soft radial deadzone, +Y up on the wire ----
  var stickResets = [];
  function bindStick(zone, side) {
    var knob = zone.querySelector('.stick-knob');
    var activeId = null, originX = 0, originY = 0, radius = 1, offX = 0, offY = 0;
    function apply(nx, ny) {
      var dz = 0.14, mag = Math.sqrt(nx * nx + ny * ny), k = 0;
      if (mag > dz) k = (Math.min(mag, 1) - dz) / (1 - dz) / mag;
      var x = Math.max(-1, Math.min(1, nx * k));
      var yUp = Math.max(-1, Math.min(1, -ny * k));   // screen y grows down, protocol +Y is up
      x = Math.round(x * 1000) / 1000; yUp = Math.round(yUp * 1000) / 1000;
      if (side === 'L') { state.lx = x; state.ly = yUp; } else { state.rx = x; state.ry = yUp; }
      knob.style.transform = 'translate(' + (offX + nx * radius).toFixed(1) + 'px,' + (offY + ny * radius).toFixed(1) + 'px)';
      queueSend();
    }
    function move(e) {
      if (e.pointerId !== activeId) return;
      e.preventDefault();
      var nx = (e.clientX - originX) / radius, ny = (e.clientY - originY) / radius;
      var m = Math.sqrt(nx * nx + ny * ny);
      if (m > 1) { nx /= m; ny /= m; }
      apply(nx, ny);
    }
    function end(e) {
      if (e.pointerId !== activeId) return;
      activeId = null;
      zone.classList.remove('on');
      knob.style.transform = '';
      if (side === 'L') { state.lx = 0; state.ly = 0; } else { state.rx = 0; state.ry = 0; }
      queueSend();
    }
    zone.addEventListener('pointerdown', function (e) {
      if (activeId !== null) return;
      if (e.button !== undefined && e.button !== 0) return;
      e.preventDefault(); e.stopPropagation();
      blurActive();
      activeId = e.pointerId;
      try { zone.setPointerCapture(e.pointerId); } catch (err) {}
      zone.classList.add('on');
      var rect = zone.getBoundingClientRect();
      var cx = rect.left + rect.width / 2, cy = rect.top + rect.height / 2;
      radius = rect.width * 0.34;
      var lim = Math.max(0, rect.width / 2 - radius * 0.55);
      var ox = e.clientX - cx, oy = e.clientY - cy, d = Math.sqrt(ox * ox + oy * oy);
      if (d > lim) { ox = ox * lim / d; oy = oy * lim / d; }
      originX = cx + ox; originY = cy + oy; offX = ox; offY = oy;
      move(e);
    });
    zone.addEventListener('pointermove', move);
    zone.addEventListener('pointerup', end);
    zone.addEventListener('pointercancel', end);
    zone.addEventListener('lostpointercapture', end);
    zone.addEventListener('contextmenu', function (e) { e.preventDefault(); });
    stickResets.push(function () {
      activeId = null;
      zone.classList.remove('on');
      knob.style.transform = '';
      if (side === 'L') { state.lx = 0; state.ly = 0; } else { state.rx = 0; state.ry = 0; }
    });
  }
  bindStick($('#stickL'), 'L');
  bindStick($('#stickR'), 'R');

  function releaseAll() {
    pointers.forEach(function (p) { if (p.type === 'button' && p.el) p.el.classList.remove('on'); });
    pointers.clear();
    state.buttons = 0;
    for (var i = 0; i < stickResets.length; i++) stickResets[i]();
    sendNow();
  }
  document.addEventListener('visibilitychange', function () { if (document.hidden) releaseAll(); });
  window.addEventListener('blur', releaseAll);
  window.addEventListener('pagehide', function () { releaseAll(); try { if (ws && ws.readyState === 1) ws.send(JSON.stringify({ type: 'leave' })); } catch (e) {} });

  // ---- network: buttons 0 ms, sticks coalesced at 60 Hz, 1 s heartbeat, exponential reconnect ----
  var ws = null, joined = false, slot = 0, rtt = null;
  var manualStop = false, reconnectAttempt = 0, reconnectTimer = null;
  var pingSeq = 0, pingAt = 0, pendingSend = false, sendTimer = null;
  var hasPinParam = false;
  var pinValue = '';
  try {
    var p = new URLSearchParams(location.search).get('pin');
    if (p !== null) { hasPinParam = true; pinValue = String(p).replace(/\D/g, '').slice(0, 4); }
  } catch (e) {}

  function setConn(text, cls) { connEl.textContent = text; connEl.className = 'conn ' + (cls || ''); }
  function showBanner(text, cls) { banner.textContent = text; banner.className = 'banner ' + (cls || ''); }
  function hideBanner() { banner.className = 'banner hidden'; }
  function updateBadge(n) {
    if (n >= 1 && n <= 8) {
      badge.textContent = 'P' + n;
      badge.style.background = SLOT_COLORS[n - 1];
      badge.style.color = '#101014';
    } else {
      badge.textContent = 'P–';
      badge.style.background = '#2a2a33';
      badge.style.color = '#fff';
    }
  }
  function sendState() {
    if (!ws || ws.readyState !== 1 || !joined) return;
    var msg = { type: 'state', buttons: state.buttons, lx: state.lx, ly: state.ly, rx: state.rx, ry: state.ry };
    if (rtt !== null) msg.rtt = rtt;
    try { ws.send(JSON.stringify(msg)); } catch (e) {}
  }
  function flushSend() {
    if (sendTimer) { clearTimeout(sendTimer); sendTimer = null; }
    if (!pendingSend) return;
    pendingSend = false;
    sendState();
  }
  function queueSend() { pendingSend = true; if (!sendTimer) sendTimer = setTimeout(flushSend, 16); }
  function sendNow() { pendingSend = true; flushSend(); }

  function showGate(title, message, pin, retry) {
    gateTitle.textContent = title;
    gateMsg.textContent = message || '';
    pinInput.classList.toggle('hidden', !pin);
    gateJoin.classList.toggle('hidden', !pin);
    gateRetry.classList.toggle('hidden', !retry);
    gate.classList.remove('hidden');
    if (pin) { try { pinInput.focus(); } catch (e) {} }
  }
  function hideGate() { gate.classList.add('hidden'); }

  function sendJoin() {
    if (!ws || ws.readyState !== 1) return;
    try { ws.send(JSON.stringify({ type: 'join', pin: pinValue, name: playerName() })); } catch (e) {}
  }
  function gateJoinClicked() {
    var digits = String(pinInput.value || '').replace(/\D/g, '').slice(0, 4);
    if (digits.length !== 4) { gateMsg.textContent = '请输入 4 位数字 PIN 码'; return; }
    pinValue = digits;
    if (ws && ws.readyState === 1) { sendJoin(); gateMsg.textContent = '正在验证 PIN 码…'; }
    else { hideGate(); connect(); }
  }
  gateJoin.addEventListener('click', gateJoinClicked);
  pinInput.addEventListener('keydown', function (e) { if (e.key === 'Enter') gateJoinClicked(); });
  pinInput.addEventListener('input', function () { this.value = String(this.value || '').replace(/\D/g, '').slice(0, 4); });
  gateRetry.addEventListener('click', function () {
    manualStop = false; reconnectAttempt = 0; hideGate();
    if (ws && ws.readyState === 1) { sendJoin(); } else { connect(); }
  });

  function scheduleReconnect() {
    if (manualStop) return;
    var delay = Math.min(8000, 500 * Math.pow(2, Math.min(reconnectAttempt, 4)));
    reconnectAttempt++;
    setConn('重连中…', 'bad');
    showBanner('连接已断开，' + (delay / 1000).toFixed(delay < 1000 ? 1 : 0) + ' 秒后第 ' + reconnectAttempt + ' 次重连…', '');
    clearTimeout(reconnectTimer);
    reconnectTimer = setTimeout(connect, delay);
  }
  function connect() {
    if (manualStop) return;
    if (ws && (ws.readyState === 0 || ws.readyState === 1)) return;
    clearTimeout(reconnectTimer);
    setConn('连接中…', 'warn');
    var sock;
    try { sock = new WebSocket('ws://' + location.hostname + ':' + WS_PORT + '/'); }
    catch (e) { scheduleReconnect(); return; }
    ws = sock;
    sock.onopen = function () {
      if (ws !== sock) return;
      setConn('已连接', 'ok');
      hideBanner();
      sendJoin();
    };
    sock.onmessage = function (ev) {
      if (ws !== sock) return;
      var m;
      try { m = JSON.parse(ev.data); } catch (e) { return; }
      if (!m || typeof m !== 'object') return;
      if (m.type === 'welcome') {
        joined = true; slot = m.slot | 0; reconnectAttempt = 0;
        hideGate(); hideBanner(); updateBadge(slot);
        setConn('已加入 · P' + slot, 'ok');
        pendingSend = true; flushSend();
      } else if (m.type === 'pong') {
        if (pingAt) {
          var ms = Math.max(0, performance.now() - pingAt);
          rtt = rtt === null ? ms : rtt * 0.6 + ms * 0.4;
          pingAt = 0;
          rttEl.textContent = Math.round(rtt) + ' ms';
        }
      } else if (m.type === 'kicked') {
        joined = false; manualStop = true; updateBadge(0);
        setConn('已断开', 'bad');
        releaseAll();
        showGate('已离开房间', m.reason === 'timeout' ? '心跳超时，服务器已释放你的槽位。' : '你已被房主移出房间。', false, true);
        try { sock.close(); } catch (e) {}
      } else if (m.type === 'error') {
        joined = false; updateBadge(0);
        var code = m.code || '';
        setConn('未加入', 'warn');
        if (code === 'bad_pin') {
          pinValue = '';
          pinInput.value = '';
          showGate('需要 PIN 码', '房间开启了 PIN 码保护，请输入 4 位数字 PIN。', true, false);
        } else if (code === 'locked') {
          showGate('房间已锁定', '房主已锁定房间，暂时无法加入。', false, true);
        } else if (code === 'full') {
          showGate('房间已满', 'P1–P8 八个玩家槽位都已被占用。', false, true);
        } else {
          showGate('加入失败', m.message || code || '未知错误', false, true);
        }
      }
    };
    sock.onclose = function () {
      if (ws === sock) ws = null;
      joined = false; updateBadge(0); releaseAll();
      if (manualStop) { setConn('已断开', 'bad'); return; }
      scheduleReconnect();
    };
    sock.onerror = function () {};
  }

  // heartbeat every 1000 ms: one ping (with the last RTT for the iPad readout) and RTT from its pong
  setInterval(function () {
    if (!ws || ws.readyState !== 1 || !joined) return;
    pingSeq++;
    pingAt = performance.now();
    var msg = { type: 'ping', id: pingSeq };
    if (rtt !== null) msg.rtt = Math.round(rtt * 10) / 10;
    try { ws.send(JSON.stringify(msg)); } catch (e) {}
  }, 1000);

  $('#btnDisc').addEventListener('click', function () {
    manualStop = true; joined = false; reconnectAttempt = 0;
    clearTimeout(reconnectTimer);
    try { if (ws && ws.readyState === 1) ws.send(JSON.stringify({ type: 'leave' })); } catch (e) {}
    try { if (ws) ws.close(); } catch (e) {}
    ws = null;
    updateBadge(0); setConn('已断开', 'bad'); hideBanner(); releaseAll();
    showGate('已断开连接', '点击下方按钮可重新加入房间。', false, true);
  });

  // ---- fullscreen + landscape lock + wake lock (all optional, every failure ignored) ----
  var wakeLock = null;
  $('#btnFull').addEventListener('click', function () {
    var root = document.documentElement;
    try {
      if (!document.fullscreenElement && root.requestFullscreen) {
        var r = root.requestFullscreen({ navigationUI: 'hide' });
        if (r && r.catch) r.catch(function () {});
      } else if (document.fullscreenElement && document.exitFullscreen) {
        var x = document.exitFullscreen();
        if (x && x.catch) x.catch(function () {});
        return;
      }
    } catch (e) {}
    try {
      if (screen.orientation && screen.orientation.lock) {
        var l = screen.orientation.lock('landscape');
        if (l && l.catch) l.catch(function () {});
      }
    } catch (e) {}
    try {
      if (navigator.wakeLock && navigator.wakeLock.request) {
        navigator.wakeLock.request('screen').then(function (lock) { wakeLock = lock; }).catch(function () {});
      }
    } catch (e) {}
  });
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden && wakeLock === null && navigator.wakeLock && navigator.wakeLock.request) {
      try { navigator.wakeLock.request('screen').then(function (lock) { wakeLock = lock; }).catch(function () {}); } catch (e) {}
    }
  });

  // ---- global touch hygiene ----
  document.addEventListener('contextmenu', function (e) { e.preventDefault(); });
  document.addEventListener('dblclick', function (e) { e.preventDefault(); });
  document.addEventListener('gesturestart', function (e) { e.preventDefault(); });
  document.addEventListener('selectstart', function (e) { e.preventDefault(); });

  applyCfg();
  updateBadge(0);
  connect();
})();
</script>
</body>
</html>
"""#

    /// The page with the WebSocket port filled in.
    public static func page(webSocketPort: UInt16) -> String {
        pageTemplate.replacingOccurrences(of: "__WS_PORT__", with: String(webSocketPort))
    }
}
