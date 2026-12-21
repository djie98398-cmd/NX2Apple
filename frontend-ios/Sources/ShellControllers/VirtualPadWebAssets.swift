import Foundation

/// The offline H5 phone gamepad served on the HTTP port (VirtualPadServer), with the WebSocket control channel on
/// `webSocketPort`. One self-contained page: no CDN, no web font, no external image. Two landscape layouts (standard
/// Switch Pro and a simplified grip Joy-Con for party games), multi-touch through Pointer Events with per-pointer
/// capture, floating-origin sticks with a soft radial deadzone, 0 ms button sends, 60 Hz coalesced stick sends,
/// 1 s ping heartbeat with RTT, exponential reconnect, optional `?pin=XXXX` auto-join, vibration and a fullscreen /
/// orientation-lock / wake-lock request. The wire format is VirtualPadProtocol's (VirtualPadProtocol.swift).
///
/// Board 6: the face buttons keep the Switch diamond (top X = 4, right A = 1, bottom B = 2, left Y = 8); the settings
/// drawer adds two persisted swaps (`swapAB`, `swapXY`, both off by default) that exchange the bits on the phone side
/// for games with their own button habits. The page is laid out as a charcoal micro-frosted handheld: shoulder zone,
/// recessed − / + inset, floating top capsule (slot badge, RTT, layout / fullscreen / vibration / settings) and the
/// two grip zones, sized with clamp()/vmin and the safe-area insets so 19.5:9, 20:9 and 21:9 phones never overlap.
public enum VirtualPadWebAssets {
    public static let pageTemplate: String = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,minimum-scale=1,user-scalable=no,viewport-fit=cover">
<meta name="theme-color" content="#14161a">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="format-detection" content="telephone=no">
<title>NX2Apple 手机手柄</title>
<style>
:root{color-scheme:dark;--ink:#ece7db;--muted:#8f96a0;--accent:#ffd98a;--silver:#c8c1b2;--ok:#69db7c;--warn:#ffd43b;--bad:#ff6b6b;--line:rgba(255,255,255,.10)}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{margin:0;height:100%;overflow:hidden;overscroll-behavior:none;touch-action:none;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none;background:#101215;color:var(--ink);font:14px/1.35 system-ui,-apple-system,"PingFang SC","Noto Sans CJK SC","Microsoft YaHei",sans-serif}
body{position:fixed;inset:0;background:radial-gradient(125% 95% at 50% 0%,#282d36 0%,#1e2229 34%,#171a1f 64%,#121418 86%,#0e1013 100%)}
body::before{content:"";position:fixed;inset:0;pointer-events:none;z-index:0;opacity:.55;background-image:repeating-linear-gradient(0deg,rgba(255,255,255,.026) 0 1px,rgba(0,0,0,.055) 1px 2px),repeating-linear-gradient(90deg,rgba(255,255,255,.012) 0 1px,transparent 1px 3px),radial-gradient(60% 50% at 50% 42%,rgba(255,255,255,.035),rgba(0,0,0,0) 70%)}
body::after{content:"";position:fixed;inset:0;pointer-events:none;z-index:0;box-shadow:inset 0 0 120px 20px rgba(0,0,0,.55)}
button{font:inherit;color:inherit}
.hidden{display:none !important}
#chassis{position:fixed;inset:0;width:100%;height:100%;z-index:1;pointer-events:none;opacity:.9}
#stage{position:absolute;inset:0;z-index:2;touch-action:none;overflow:hidden;
  --top:calc(env(safe-area-inset-top) + 6px);
  --bot:max(8px,calc(env(safe-area-inset-bottom) + 4px));
  --edge:max(10px,env(safe-area-inset-left));
  --edgeR:max(10px,env(safe-area-inset-right));
  --k:1;--ks:min(var(--k),1.12);--op:.82;
  --capH:calc(clamp(32px,8.6vmin,44px) * var(--ks));
  --insetH:calc(clamp(30px,7.6vmin,42px) * var(--ks));
  --S:calc(clamp(96px,26vmin,176px) * var(--k));
  --D:calc(clamp(104px,28vmin,190px) * var(--k));
  --F:calc(clamp(140px,38vmin,240px) * var(--k));
  --gap:clamp(10px,2.2vw,26px);
  --shH:calc(clamp(32px,9vmin,54px) * var(--ks));
  --shW:calc(clamp(54px,15.5vmin,98px) * var(--ks));
  --shMiniW:calc(clamp(34px,9.6vmin,58px) * var(--ks));
}
.key{position:relative;appearance:none;-webkit-appearance:none;border:1px solid rgba(255,255,255,.10);background:linear-gradient(180deg,#2d323b 0%,#20242b 52%,#171a1f 100%);color:var(--ink);font-weight:700;display:flex;align-items:center;justify-content:center;padding:0;margin:0;touch-action:none;opacity:var(--op);transition:transform .045s ease,background .06s ease,box-shadow .06s ease,color .06s ease;outline:none;pointer-events:auto;z-index:2;box-shadow:inset 0 1px 0 rgba(255,255,255,.14),inset 0 -2px 3px rgba(0,0,0,.55),0 3px 6px rgba(0,0,0,.45)}
.key.on{transform:translateY(1.5px) scale(.965);background:linear-gradient(180deg,#4b4130 0%,#2f2820 100%);color:#ffe6b0;border-color:rgba(255,220,150,.55);box-shadow:inset 0 0 12px rgba(255,214,150,.35),0 0 16px rgba(255,214,150,.22),0 1px 2px rgba(0,0,0,.5)}
/* ---- top shoulder clusters ---- */
.cluster{position:absolute;top:var(--top);display:flex;align-items:center;gap:clamp(4px,1vw,8px);z-index:6;transform:translate(var(--ox,0px),var(--oy,0px))}
.cluster.left{left:var(--edge)}
.cluster.right{right:var(--edgeR)}
.sh{width:var(--shW);height:var(--shH);font-size:clamp(11px,2.9vmin,16px);font-weight:800;letter-spacing:.5px}
.sh.zl{border-radius:calc(var(--shH) * .98) calc(var(--shH) * .40) calc(var(--shH) * .40) calc(var(--shH) * .98);background:linear-gradient(180deg,#333944 0%,#232830 48%,#181b20 100%)}
.sh.zr{border-radius:calc(var(--shH) * .40) calc(var(--shH) * .98) calc(var(--shH) * .98) calc(var(--shH) * .40);background:linear-gradient(180deg,#333944 0%,#232830 48%,#181b20 100%)}
.sh.mini{width:var(--shMiniW);height:calc(var(--shH) * .62);border-radius:999px;font-size:clamp(9px,2.2vmin,12px);color:var(--muted);background:linear-gradient(180deg,#22262d,#14171b);box-shadow:inset 0 2px 4px rgba(0,0,0,.72),0 1px 0 rgba(255,255,255,.05)}
.sh.mini.on{color:#ffe6b0}
/* ---- floating top capsule ---- */
#capsule{position:absolute;top:var(--top);left:50%;transform:translateX(-50%);z-index:8;display:flex;align-items:center;gap:clamp(4px,1.1vmin,8px);height:var(--capH);padding:0 clamp(6px,1.4vmin,10px);border-radius:999px;white-space:nowrap;
  background:linear-gradient(180deg,rgba(46,52,62,.86),rgba(22,25,31,.92));border:1px solid rgba(255,255,255,.11);
  box-shadow:inset 0 1px 0 rgba(255,255,255,.15),inset 0 -1px 0 rgba(0,0,0,.55),0 8px 22px rgba(0,0,0,.5);
  -webkit-backdrop-filter:blur(14px) saturate(1.2);backdrop-filter:blur(14px) saturate(1.2)}
.badge{display:inline-flex;align-items:center;justify-content:center;min-width:clamp(32px,8.2vmin,42px);height:calc(var(--capH) - 10px);padding:0 8px;border-radius:999px;font-weight:800;font-size:clamp(11px,2.9vmin,14px);letter-spacing:.4px;background:#2a2e36;color:#fff;flex:none;box-shadow:inset 0 1px 0 rgba(255,255,255,.22),0 0 0 1px rgba(255,255,255,.08)}
.rtt{font-size:clamp(10px,2.5vmin,12px);font-weight:600;color:var(--muted);font-variant-numeric:tabular-nums;min-width:clamp(38px,9.5vmin,50px);text-align:center;flex:none}
.vsep{width:1px;height:56%;flex:none;background:linear-gradient(180deg,rgba(255,255,255,0),rgba(255,255,255,.24),rgba(255,255,255,0))}
.cap{flex:none;height:calc(var(--capH) - 10px);padding:0 clamp(7px,1.7vmin,11px);border-radius:999px;border:1px solid rgba(255,255,255,.10);background:linear-gradient(180deg,rgba(255,255,255,.09),rgba(255,255,255,.02));color:var(--ink);font-size:clamp(10px,2.5vmin,12px);font-weight:700;line-height:1;white-space:nowrap;touch-action:manipulation}
.cap.on{background:linear-gradient(180deg,#ffe4a6,#e8bd6c);color:#1a1408;border-color:rgba(255,235,190,.85);box-shadow:0 0 12px rgba(255,217,138,.28)}
/* ---- status slot below the − / + inset ---- */
.center-slot{position:absolute;left:50%;top:calc(var(--top) + var(--capH) + var(--insetH) + clamp(18px,4vmin,26px));transform:translateX(-50%);z-index:7;display:flex;flex-direction:column;align-items:center;gap:6px;max-width:92vw;pointer-events:none}
.conn{font-size:clamp(10px,2.4vmin,12px);font-weight:600;padding:2px 10px;border-radius:999px;background:rgba(18,20,24,.78);border:1px solid rgba(255,255,255,.08);color:var(--muted);white-space:nowrap}
.conn.ok{display:none}
.conn.warn{color:var(--warn)}
.conn.bad{color:var(--bad)}
.banner{background:rgba(96,36,36,.92);border:1px solid rgba(255,107,107,.55);color:#ffe3e3;padding:6px 14px;border-radius:999px;font-size:clamp(10px,2.4vmin,12px);font-weight:600;text-align:center;box-shadow:0 8px 22px rgba(0,0,0,.45);-webkit-backdrop-filter:blur(10px);backdrop-filter:blur(10px)}
.banner.warn{background:rgba(92,70,14,.92);border-color:rgba(255,212,59,.5);color:#fff3bf}
/* ---- centre − / + inset ---- */
.inset{position:absolute;top:calc(var(--top) + var(--capH) + clamp(10px,2.6vmin,16px));left:50%;transform:translate(calc(-50% + var(--ox,0px)),var(--oy,0px));z-index:5;display:flex;align-items:center;gap:clamp(22px,5.4vmin,44px);height:var(--insetH);padding:0 clamp(18px,4.6vmin,36px);border-radius:16px;
  background:linear-gradient(180deg,rgba(10,12,15,.72),rgba(26,30,37,.46));border:1px solid rgba(255,255,255,.08);
  box-shadow:inset 0 2px 5px rgba(0,0,0,.76),inset 0 -1px 0 rgba(255,255,255,.08),0 4px 12px rgba(0,0,0,.35)}
.sys{width:calc(clamp(42px,11vmin,66px) * var(--ks));height:calc(var(--insetH) - 10px);border-radius:999px;font-size:clamp(14px,3.6vmin,20px);font-weight:700;line-height:1;padding:0 0 2px}
/* ---- sticks ---- */
.stick-pad{position:absolute;left:0;top:calc(var(--top) + var(--shH) + 8px);width:44%;bottom:0;z-index:2;touch-action:none}
#stage:not(.stick-follow) .stick-pad,#stage.editing .stick-pad{pointer-events:none}
.stick-zone{position:absolute;width:var(--S);height:var(--S);border-radius:50%;touch-action:none;z-index:3}
#stickL{left:calc(var(--edge) + clamp(12px,2.4vw,30px));top:55%;transform:translate(calc(var(--ox,0px) + var(--fx,0px)),calc(-50% + var(--oy,0px) + var(--fy,0px)))}
#stickL:not(.on):not(.dragging){transition:transform .12s cubic-bezier(.22,1,.36,1)}
#stickR{left:calc(68.5% - var(--S) * .5);bottom:calc(var(--bot) + clamp(10px,3.2vmin,22px));transform:translate(var(--ox,0px),var(--oy,0px))}
.stick-ring{position:absolute;inset:0;border-radius:50%;padding:clamp(3px,.9vmin,5px);background:conic-gradient(from 205deg,#7d776a 0deg,#dcd5c4 52deg,#c8c1b2 110deg,#857f72 170deg,#e6dfce 236deg,#b9b2a3 300deg,#8a8476 360deg);
  box-shadow:0 10px 22px rgba(0,0,0,.55),inset 0 1px 1px rgba(255,255,255,.38),inset 0 -2px 3px rgba(0,0,0,.45)}
.stick-well{width:100%;height:100%;border-radius:50%;position:relative;background:radial-gradient(circle at 50% 38%,#272c34 0%,#15181c 62%,#0c0e11 100%);box-shadow:inset 0 3px 8px rgba(0,0,0,.82),inset 0 -1px 0 rgba(255,255,255,.06)}
.stick-well::before{content:"";position:absolute;inset:20%;border-radius:50%;border:1px dashed rgba(255,255,255,.07)}
.stick-knob{position:absolute;left:50%;top:50%;width:46%;height:46%;margin:-23% 0 0 -23%;border-radius:50%;will-change:transform;pointer-events:none;
  background:radial-gradient(circle at 40% 32%,#474e58 0%,#262b32 46%,#121519 100%);
  box-shadow:0 5px 10px rgba(0,0,0,.6),inset 0 1px 1px rgba(255,255,255,.26),inset 0 -3px 6px rgba(0,0,0,.75)}
.stick-knob::after{content:"";position:absolute;inset:26%;border-radius:50%;background:radial-gradient(circle at 42% 36%,rgba(255,255,255,.16),rgba(255,255,255,0) 70%)}
.stick-zone.on .stick-ring{box-shadow:0 0 0 1px rgba(232,224,206,.55),0 0 22px rgba(200,193,178,.28),0 10px 22px rgba(0,0,0,.55),inset 0 1px 1px rgba(255,255,255,.42)}
/* ---- one-piece D-pad ---- */
.dpad{position:absolute;left:calc(31% - var(--D) * .5);bottom:calc(var(--bot) + clamp(10px,3.2vmin,22px));width:var(--D);height:var(--D);z-index:4;touch-action:none;transform:translate(var(--ox,0px),var(--oy,0px))}
.dpad-shape{position:absolute;inset:0;width:100%;height:100%;pointer-events:none;filter:drop-shadow(0 4px 5px rgba(0,0,0,.55)) drop-shadow(0 -1px 0 rgba(255,255,255,.07))}
.dpad-shape rect{fill:#23272e;stroke:rgba(255,255,255,.09);stroke-width:1;vector-effect:non-scaling-stroke}
.dpad-hub{position:absolute;left:50%;top:50%;width:22%;height:22%;margin:-11% 0 0 -11%;border-radius:50%;background:radial-gradient(circle at 50% 40%,#2c3139,#15181c);box-shadow:inset 0 1px 1px rgba(255,255,255,.10),0 1px 2px rgba(0,0,0,.5);pointer-events:none}
.dpad .d{position:absolute;width:34%;height:34%;background:none;border:0;box-shadow:none;pointer-events:none;color:rgba(226,220,206,.62);font-size:calc(var(--D) * .15);line-height:1;z-index:2;opacity:1;text-shadow:0 1px 0 rgba(0,0,0,.8)}
.dpad .d.on{transform:none;background:radial-gradient(circle at 50% 50%,rgba(255,216,150,.26),rgba(255,216,150,0) 70%);color:#ffe6b0;box-shadow:none;text-shadow:0 0 10px rgba(255,214,150,.6)}
.dpad .up{left:33%;top:0}.dpad .down{left:33%;bottom:0}.dpad .left{left:0;top:33%}.dpad .right{right:0;top:33%}
/* ---- ABXY diamond ---- */
.faces{position:absolute;right:calc(var(--edgeR) + clamp(12px,2.4vw,30px));top:55%;transform:translate(var(--ox,0px),calc(-50% + var(--oy,0px)));width:var(--F);height:var(--F);z-index:4}
.face{position:absolute;width:38%;height:38%;border-radius:50%;font-size:calc(var(--F) * .2);font-weight:800;letter-spacing:0;color:#f1ecdf;text-shadow:0 1px 0 rgba(0,0,0,.85),0 -1px 0 rgba(255,255,255,.10);
  background:radial-gradient(circle at 50% 26%,#3d434c 0%,#272b32 55%,#171a1e 100%);border:1px solid rgba(255,255,255,.12);
  box-shadow:inset 0 1px 0 rgba(255,255,255,.26),inset 0 -3px 5px rgba(0,0,0,.6),0 4px 8px rgba(0,0,0,.5)}
.face.on{transform:translateY(2px) scale(.97);background:radial-gradient(circle at 50% 30%,#5b4e39 0%,#3a3125 60%,#221c14 100%);color:#fff1cf;border-color:rgba(255,220,150,.5);
  box-shadow:inset 0 2px 6px rgba(0,0,0,.6),inset 0 0 12px rgba(255,216,150,.30),0 1px 2px rgba(0,0,0,.5),0 0 14px rgba(255,214,150,.20);text-shadow:0 1px 0 rgba(0,0,0,.9)}
.face.pos-top{left:31%;top:0;--pc:#63b3ff}.face.pos-right{right:0;top:31%;--pc:#ff8787}
.face.pos-bottom{left:31%;bottom:0;--pc:#ffd43b}.face.pos-left{left:0;top:31%;--pc:#8ce99a}
[data-labels="positions"] .face .lt{display:none}
[data-labels="positions"] .face{color:var(--pc);border-color:var(--pc);background:rgba(255,255,255,.05)}
[data-labels="positions"] .face::before{content:attr(data-pos);font-size:.92em;line-height:1}
[data-labels="positions"] .face.on{background:var(--pc);color:#111;border-color:#fff}
/* ---- horizontal Joy-Con grip ---- */
#stage[data-layout="joycon"] .dpad,#stage[data-layout="joycon"] #stickR,#stage[data-layout="joycon"] .zl,#stage[data-layout="joycon"] .zr,#stage[data-layout="joycon"] .sh.mini{display:none}
#stage[data-layout="joycon"] #stickL{top:57%;bottom:auto;left:calc(var(--edge) + clamp(18px,4vw,46px));transform:translate(calc(var(--ox,0px) + var(--fx,0px)),calc(-50% + var(--oy,0px) + var(--fy,0px)));width:calc(var(--S) * 1.28);height:calc(var(--S) * 1.28)}
#stage[data-layout="joycon"] .faces{top:57%;right:calc(var(--edgeR) + clamp(18px,4vw,46px));transform:translate(var(--ox,0px),calc(-50% + var(--oy,0px)));width:calc(var(--F) * 1.18);height:calc(var(--F) * 1.18)}
#stage[data-layout="joycon"] .face{font-size:calc(var(--F) * .24)}
/* ---- drag-to-edit position mode ---- */
#editBar{position:absolute;top:var(--top);left:50%;transform:translateX(-50%);z-index:25;display:flex;align-items:center;gap:clamp(6px,1.5vmin,10px);height:var(--capH);padding:0 clamp(8px,1.8vmin,14px);border-radius:999px;white-space:nowrap;
  background:linear-gradient(180deg,rgba(62,52,32,.95),rgba(32,27,18,.96));border:1px solid rgba(255,217,138,.55);
  box-shadow:0 8px 24px rgba(0,0,0,.55),0 0 18px rgba(255,217,138,.18);-webkit-backdrop-filter:blur(14px);backdrop-filter:blur(14px)}
#editBar .edit-tip{font-size:clamp(10px,2.5vmin,12.5px);font-weight:700;color:#ffe6b0;letter-spacing:.2px}
#stage.editing #capsule{opacity:0;pointer-events:none}
#stage.editing [data-drag]{outline:2px dashed rgba(255,217,138,.78);outline-offset:4px;cursor:grab;box-shadow:0 0 0 4px rgba(255,217,138,.10)}
#stage.editing [data-drag].dragging{outline:2px solid #ffe6b0;cursor:grabbing;z-index:20;box-shadow:0 0 0 6px rgba(255,217,138,.22),0 12px 28px rgba(0,0,0,.55)}
#stage.editing [data-drag] *{pointer-events:none}
/* ---- settings drawer ---- */
.drawer{position:fixed;inset:0;z-index:60;display:flex;align-items:center;justify-content:center;padding:14px;background:rgba(6,7,9,.62);-webkit-backdrop-filter:blur(6px);backdrop-filter:blur(6px);touch-action:auto}
.drawer-card{width:min(380px,94vw);max-height:calc(100dvh - 24px);overflow:auto;border-radius:22px;padding:14px 16px 16px;display:flex;flex-direction:column;gap:11px;touch-action:auto;
  background:linear-gradient(180deg,rgba(44,50,60,.94),rgba(22,25,31,.96));border:1px solid rgba(255,255,255,.12);
  box-shadow:0 24px 60px rgba(0,0,0,.65),inset 0 1px 0 rgba(255,255,255,.14);-webkit-backdrop-filter:blur(18px) saturate(1.2);backdrop-filter:blur(18px) saturate(1.2)}
.drawer-head{display:flex;align-items:center;justify-content:space-between;gap:10px}
.drawer-head strong{font-size:16px;font-weight:800;letter-spacing:.3px}
.drawer .row{display:flex;align-items:center;justify-content:space-between;gap:12px;font-size:13px;color:var(--ink)}
.drawer .row>span{color:var(--muted)}
.seg{display:flex;padding:2px;border-radius:999px;background:rgba(0,0,0,.35);border:1px solid rgba(255,255,255,.07)}
.seg button{border:0;background:none;color:var(--muted);font-size:12px;font-weight:700;padding:6px 14px;border-radius:999px;touch-action:manipulation}
.seg button.on{background:linear-gradient(180deg,#ffe4a6,#e8bd6c);color:#1a1408}
.switch input{appearance:none;-webkit-appearance:none;width:46px;height:26px;border-radius:999px;margin:0;position:relative;background:#1a1d22;border:1px solid rgba(255,255,255,.12);box-shadow:inset 0 2px 4px rgba(0,0,0,.6);transition:background .15s ease;touch-action:manipulation}
.switch input::after{content:"";position:absolute;left:2px;top:2px;width:20px;height:20px;border-radius:50%;background:radial-gradient(circle at 40% 32%,#e9e4d8,#a9a293);box-shadow:0 2px 4px rgba(0,0,0,.5);transition:transform .15s ease}
.switch input:checked{background:linear-gradient(180deg,#e8bd6c,#c8963f);border-color:rgba(255,235,190,.7)}
.switch input:checked::after{transform:translateX(20px);background:radial-gradient(circle at 40% 32%,#fff,#f1e6c8)}
.slider{display:flex;flex-direction:column;gap:5px;font-size:12px;color:var(--muted)}
.slider span{color:var(--ink);font-weight:700;margin-left:6px}
.slider input[type=range]{width:100%;accent-color:var(--accent);touch-action:auto;height:26px}
.actions{display:flex;gap:10px;margin-top:2px}
.actions button{flex:1 1 0;height:40px;border-radius:14px;font-size:13px;font-weight:700;touch-action:manipulation}
.ghost{border:1px solid rgba(255,255,255,.14);background:rgba(255,255,255,.05);color:var(--ink)}
.ghost.danger{color:#ffb3b3;border-color:rgba(255,107,107,.45)}
/* ---- PIN gate / rotate ---- */
.gate{position:fixed;inset:0;z-index:70;display:flex;align-items:center;justify-content:center;background:rgba(5,6,8,.82);padding:16px;touch-action:auto}
.gate-card{width:min(360px,92vw);background:linear-gradient(180deg,rgba(42,48,58,.96),rgba(20,23,28,.98));border:1px solid rgba(255,255,255,.12);border-radius:22px;padding:20px 18px;display:flex;flex-direction:column;gap:12px;box-shadow:0 20px 60px rgba(0,0,0,.6);text-align:center}
.gate-title{font-size:18px;font-weight:800}
.gate-msg{font-size:13px;color:var(--muted);line-height:1.5}
#pinInput{width:100%;height:52px;border-radius:14px;border:1px solid rgba(255,255,255,.14);background:#0f1115;color:var(--ink);font-size:28px;font-weight:800;letter-spacing:12px;text-align:center;padding:0 0 0 12px;outline:none;touch-action:manipulation;user-select:text;-webkit-user-select:text}
.primary{height:46px;border-radius:14px;border:0;background:linear-gradient(180deg,#ffe4a6,#e8bd6c);color:#17120a;font-weight:800;font-size:15px;touch-action:manipulation}
.gate .ghost{height:42px;border-radius:14px;font-weight:700;font-size:14px}
#rotate{display:none;position:fixed;inset:0;z-index:80;background:rgba(10,12,15,.97);flex-direction:column;align-items:center;justify-content:center;gap:10px;text-align:center;padding:24px}
#rotate .rot-ico{font-size:54px;line-height:1;animation:spin 2.2s ease-in-out infinite}
#rotate small{color:var(--muted)}
@keyframes spin{0%,100%{transform:rotate(0) scale(1)}45%{transform:rotate(90deg) scale(1.08)}70%{transform:rotate(90deg) scale(1.08)}}
@media (orientation:portrait){#rotate{display:flex}}
@media (max-width:600px){#capsule{gap:3px;padding:0 5px}.cap{padding:0 5px;font-size:9.5px}.badge{min-width:28px;padding:0 5px}.rtt{min-width:30px;font-size:9.5px}.cluster{gap:4px}}
@media (max-height:330px){.drawer{padding:8px}.drawer-card{padding:10px 12px 12px;gap:8px}}
</style>
</head>
<body>
<svg id="chassis" viewBox="0 0 1200 560" preserveAspectRatio="none" aria-hidden="true">
  <g fill="none" stroke-linecap="round" stroke-linejoin="round" vector-effect="non-scaling-stroke">
    <path d="M40 58 Q58 88 118 88 H1082 Q1142 88 1160 58" stroke="rgba(0,0,0,.55)" stroke-width="2" transform="translate(0,1.5)"/>
    <path d="M40 58 Q58 88 118 88 H1082 Q1142 88 1160 58" stroke="rgba(255,255,255,.07)" stroke-width="1"/>
    <path d="M30 400 C56 512 176 548 330 552" stroke="rgba(0,0,0,.55)" stroke-width="2" transform="translate(0,1.5)"/>
    <path d="M30 400 C56 512 176 548 330 552" stroke="rgba(255,255,255,.07)" stroke-width="1"/>
    <path d="M1170 400 C1144 512 1024 548 870 552" stroke="rgba(0,0,0,.55)" stroke-width="2" transform="translate(0,1.5)"/>
    <path d="M1170 400 C1144 512 1024 548 870 552" stroke="rgba(255,255,255,.07)" stroke-width="1"/>
    <path d="M392 556 Q600 534 808 556" stroke="rgba(255,255,255,.05)" stroke-width="1"/>
  </g>
</svg>
<main id="stage" data-layout="pro" data-labels="letters">
  <div id="clusterL" class="cluster left" data-drag="shL">
    <button class="key sh zl" type="button" data-bit="256" data-name="ZL"><span>ZL</span></button>
    <button class="key sh l" type="button" data-bit="64" data-name="L"><span class="lt">L</span></button>
    <button class="key sh mini" type="button" data-bit="16" data-name="LS"><span>L3</span></button>
  </div>
  <div id="clusterR" class="cluster right" data-drag="shR">
    <button class="key sh mini" type="button" data-bit="32" data-name="RS"><span>R3</span></button>
    <button class="key sh r" type="button" data-bit="128" data-name="R"><span class="lt">R</span></button>
    <button class="key sh zr" type="button" data-bit="512" data-name="ZR"><span>ZR</span></button>
  </div>
  <div id="capsule">
    <span id="slotBadge" class="badge">P–</span>
    <span id="rtt" class="rtt">-- ms</span>
    <span class="vsep"></span>
    <button id="btnLayout" class="cap" type="button">Pro</button>
    <button id="btnFull" class="cap" type="button">全屏</button>
    <button id="btnVib" class="cap on" type="button">震动</button>
    <button id="btnTune" class="cap" type="button">设置</button>
  </div>
  <div id="editBar" class="hidden" role="region" aria-label="调整按键位置">
    <span class="edit-tip">拖动虚线控件微调位置</span>
    <button id="btnEditReset" class="cap" type="button">重置默认</button>
    <button id="btnEditDone" class="cap on" type="button">完成</button>
  </div>
  <div id="sysGroup" class="inset" data-drag="sys">
    <button class="key sys" type="button" data-bit="2048" data-name="Minus"><span>−</span></button>
    <button class="key sys" type="button" data-bit="1024" data-name="Plus"><span>+</span></button>
  </div>
  <div class="center-slot">
    <span id="conn" class="conn">连接中…</span>
    <div id="banner" class="banner hidden"></div>
  </div>
  <div id="stickLPad" class="stick-pad" aria-hidden="true"></div>
  <div class="stick-zone" id="stickL" data-drag="stickL" aria-label="左摇杆"><div class="stick-ring"><div class="stick-well"></div></div><div class="stick-knob"></div></div>
  <div class="dpad" id="dpad" data-drag="dpad" aria-label="方向键">
    <svg class="dpad-shape" viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true"><rect x="32" y="3" width="36" height="94" rx="12"/><rect x="3" y="32" width="94" height="36" rx="12"/></svg>
    <div class="dpad-hub"></div>
    <button class="key d up" type="button" data-bit="8192" data-name="Up" tabindex="-1" aria-hidden="true"><span>▲</span></button>
    <button class="key d left" type="button" data-bit="4096" data-name="Left" tabindex="-1" aria-hidden="true"><span>◀</span></button>
    <button class="key d right" type="button" data-bit="16384" data-name="Right" tabindex="-1" aria-hidden="true"><span>▶</span></button>
    <button class="key d down" type="button" data-bit="32768" data-name="Down" tabindex="-1" aria-hidden="true"><span>▼</span></button>
  </div>
  <div class="stick-zone" id="stickR" data-drag="stickR" aria-label="右摇杆"><div class="stick-ring"><div class="stick-well"></div></div><div class="stick-knob"></div></div>
  <div class="faces" id="faces" data-drag="faces" aria-label="ABXY">
    <button class="key face pos-top" type="button" data-bit="4" data-name="X" data-pos="▲"><span class="lt">X</span></button>
    <button class="key face pos-right" type="button" data-bit="1" data-name="A" data-pos="▶"><span class="lt">A</span></button>
    <button class="key face pos-bottom" type="button" data-bit="2" data-name="B" data-pos="▼"><span class="lt">B</span></button>
    <button class="key face pos-left" type="button" data-bit="8" data-name="Y" data-pos="◀"><span class="lt">Y</span></button>
  </div>
</main>
<div id="tune" class="drawer hidden" role="dialog" aria-label="手柄设置">
  <div class="drawer-card">
    <div class="drawer-head"><strong>手柄设置</strong><button id="tuneClose" class="cap" type="button">完成</button></div>
    <div class="row"><span>按键印字</span><div class="seg"><button id="labLetters" type="button">字母</button><button id="labPos" type="button">位置</button></div></div>
    <label class="row switch"><span>互换 A/B</span><input id="optSwapAB" type="checkbox"></label>
    <label class="row switch"><span>互换 X/Y</span><input id="optSwapXY" type="checkbox"></label>
    <label class="row switch"><span>左摇杆跟随</span><input id="optStickFollow" type="checkbox"></label>
    <label class="slider">按键透明度 <span id="opVal">82%</span><input id="optOpacity" type="range" min="30" max="100" step="1" value="82"></label>
    <label class="slider">按键缩放 <span id="scVal">100%</span><input id="optScale" type="range" min="80" max="130" step="5" value="100"></label>
    <div class="actions"><button id="btnEditPos" class="ghost" type="button">调整按键位置</button><button id="btnResetPos" class="ghost" type="button">恢复默认位置</button></div>
    <div class="actions"><button id="btnDisc" class="ghost danger" type="button">断开</button><button id="btnReconnect" class="ghost" type="button">重新连接</button></div>
  </div>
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
  var POS_KEY = 'nx2apple.pad.pos';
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
  var editBar = $('#editBar');
  var editing = false;

  // ---- custom control positions (viewport % offsets, separated per layout) ----
  var dragEls = document.querySelectorAll('[data-drag]');
  var posStore = { pro: {}, joycon: {} };
  try {
    var savedPos = JSON.parse(localStorage.getItem(POS_KEY) || 'null');
    if (savedPos && typeof savedPos === 'object') {
      ['pro', 'joycon'].forEach(function (lk) {
        if (savedPos[lk] && typeof savedPos[lk] === 'object') {
          var src = savedPos[lk], dst = {};
          Object.keys(src).forEach(function (k) {
            var v = src[k];
            if (v && typeof v.x === 'number' && typeof v.y === 'number' && isFinite(v.x) && isFinite(v.y)) {
              dst[k] = { x: Math.max(-100, Math.min(100, v.x)), y: Math.max(-100, Math.min(100, v.y)) };
            }
          });
          posStore[lk] = dst;
        }
      });
    }
  } catch (e) {}
  function savePos() { try { localStorage.setItem(POS_KEY, JSON.stringify(posStore)); } catch (e) {} }
  function layoutKey() { return cfg.layout === 'joycon' ? 'joycon' : 'pro'; }
  function applyPos() {
    var map = posStore[layoutKey()] || {};
    for (var i = 0; i < dragEls.length; i++) {
      var el = dragEls[i];
      var key = el.getAttribute('data-drag');
      var o = map[key];
      el.style.setProperty('--ox', o ? (o.x + 'vw') : '0px');
      el.style.setProperty('--oy', o ? (o.y + 'vh') : '0px');
    }
  }
  function resetAllPos() {
    posStore = { pro: {}, joycon: {} };
    try { localStorage.removeItem(POS_KEY); } catch (e) {}
    applyPos();
  }
  function setEditMode(on) {
    var next = !!on;
    if (next === editing) return;
    if (next) {
      releaseAll();
      editing = true;
      tune.classList.add('hidden');
      stage.classList.add('editing');
      editBar.classList.remove('hidden');
      $('#btnEditPos').textContent = '退出位置调整';
    } else {
      editing = false;
      stage.classList.remove('editing');
      editBar.classList.add('hidden');
      for (var i = 0; i < dragEls.length; i++) dragEls[i].classList.remove('dragging');
      $('#btnEditPos').textContent = '调整按键位置';
      savePos();
    }
  }

  // ---- settings (localStorage) ----
  var cfg = { layout: 'pro', labels: 'letters', opacity: 0.82, scale: 1, vib: true, swapAB: false, swapXY: false, stickFollow: true };
  try {
    var saved = JSON.parse(localStorage.getItem(CFG_KEY) || 'null');
    if (saved && typeof saved === 'object') {
      if (saved.layout === 'pro' || saved.layout === 'joycon') cfg.layout = saved.layout;
      if (saved.labels === 'letters' || saved.labels === 'positions') cfg.labels = saved.labels;
      if (typeof saved.opacity === 'number' && saved.opacity >= 0.3 && saved.opacity <= 1) cfg.opacity = saved.opacity;
      if (typeof saved.scale === 'number' && saved.scale >= 0.8 && saved.scale <= 1.3) cfg.scale = saved.scale;
      if (typeof saved.vib === 'boolean') cfg.vib = saved.vib;
      if (typeof saved.swapAB === 'boolean') cfg.swapAB = saved.swapAB;
      if (typeof saved.swapXY === 'boolean') cfg.swapXY = saved.swapXY;
      if (typeof saved.stickFollow === 'boolean') cfg.stickFollow = saved.stickFollow;
    }
  } catch (e) {}
  function saveCfg() { try { localStorage.setItem(CFG_KEY, JSON.stringify(cfg)); } catch (e) {} }
  function applyCfg() {
    var joy = cfg.layout === 'joycon';
    stage.setAttribute('data-layout', joy ? 'joycon' : 'pro');
    stage.setAttribute('data-labels', cfg.labels === 'positions' ? 'positions' : 'letters');
    stage.style.setProperty('--op', String(cfg.opacity));
    stage.style.setProperty('--k', String(cfg.scale));
    var lts = document.querySelectorAll('.cluster .sh .lt');
    for (var i = 0; i < lts.length; i++) {
      var el = lts[i];
      var name = el.parentNode.getAttribute('data-name') || '';
      el.textContent = joy ? ('S' + name) : name;
    }
    $('#btnLayout').textContent = joy ? 'Joy-Con' : 'Pro';
    $('#btnVib').classList.toggle('on', !!cfg.vib);
    $('#optSwapAB').checked = !!cfg.swapAB;
    $('#optSwapXY').checked = !!cfg.swapXY;
    $('#optStickFollow').checked = !!cfg.stickFollow;
    stage.classList.toggle('stick-follow', !!cfg.stickFollow);
    $('#labLetters').classList.toggle('on', cfg.labels !== 'positions');
    $('#labPos').classList.toggle('on', cfg.labels === 'positions');
    $('#optOpacity').value = String(Math.round(cfg.opacity * 100));
    $('#optScale').value = String(Math.round(cfg.scale * 100));
    $('#opVal').textContent = Math.round(cfg.opacity * 100) + '%';
    $('#scVal').textContent = Math.round(cfg.scale * 100) + '%';
    applyPos();
  }
  $('#btnLayout').addEventListener('click', function () { cfg.layout = cfg.layout === 'joycon' ? 'pro' : 'joycon'; saveCfg(); applyCfg(); });
  $('#btnVib').addEventListener('click', function () { cfg.vib = !cfg.vib; saveCfg(); applyCfg(); if (cfg.vib) vibrate(14); });
  $('#btnTune').addEventListener('click', function () { tune.classList.toggle('hidden'); });
  $('#tuneClose').addEventListener('click', function () { tune.classList.add('hidden'); });
  $('#btnEditPos').addEventListener('click', function () { setEditMode(!editing); });
  $('#btnResetPos').addEventListener('click', function () { resetAllPos(); });
  $('#btnEditDone').addEventListener('click', function () { setEditMode(false); });
  $('#btnEditReset').addEventListener('click', function () { resetAllPos(); });
  $('#labLetters').addEventListener('click', function () { cfg.labels = 'letters'; saveCfg(); applyCfg(); });
  $('#labPos').addEventListener('click', function () { cfg.labels = 'positions'; saveCfg(); applyCfg(); });
  $('#optSwapAB').addEventListener('change', function () { cfg.swapAB = !!this.checked; saveCfg(); applyCfg(); recomputeButtons(); sendNow(); });
  $('#optSwapXY').addEventListener('change', function () { cfg.swapXY = !!this.checked; saveCfg(); applyCfg(); recomputeButtons(); sendNow(); });
  $('#optStickFollow').addEventListener('change', function () { cfg.stickFollow = !!this.checked; saveCfg(); applyCfg(); });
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
  var pointers = new Map();   // pointerId -> { type: 'button', bit, el }
  // Face swaps are applied on the phone side: A (bit 0) <-> B (bit 1), X (bit 2) <-> Y (bit 3). Off by default.
  function mappedMask() {
    var mask = 0;
    pointers.forEach(function (p) { if (p.type === 'button') mask |= p.bit; });
    if (cfg.swapAB) mask = ((mask & 1) << 1) | ((mask & 2) >> 1) | (mask & ~3);
    if (cfg.swapXY) mask = ((mask & 4) << 1) | ((mask & 8) >> 1) | (mask & ~12);
    return mask & 0xFFFF;
  }
  function recomputeButtons() {
    state.buttons = mappedMask();
    return state.buttons;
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
      if (el.closest && el.closest('#dpad')) return;   // the D-pad zone owns its pointers (slide between directions)
      var bit = parseInt(el.getAttribute('data-bit'), 10) || 0;
      el.addEventListener('pointerdown', function (e) {
        if (editing) return;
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

  // ---- one-piece D-pad: one pointer slides between directions, other fingers stay free ----
  var dpad = $('#dpad');
  var dpadEls = { up: dpad.querySelector('.up'), down: dpad.querySelector('.down'), left: dpad.querySelector('.left'), right: dpad.querySelector('.right') };
  var DPAD_BITS = { up: 8192, down: 32768, left: 4096, right: 16384 };
  var dpadPointer = null, dpadDir = null;
  function dpadDirAt(x, y) {
    var r = dpad.getBoundingClientRect();
    var dx = x - (r.left + r.width / 2), dy = y - (r.top + r.height / 2);
    var ax = Math.abs(dx), ay = Math.abs(dy);
    if (ax < r.width * 0.11 && ay < r.width * 0.11) return null;
    if (ax >= ay) return dx > 0 ? 'right' : 'left';
    return dy > 0 ? 'down' : 'up';
  }
  function setDpadDir(dir) {
    if (dir === dpadDir) return;
    if (dpadDir && dpadEls[dpadDir]) dpadEls[dpadDir].classList.remove('on');
    dpadDir = dir;
    if (dpadPointer !== null) {
      if (dir) pointers.set(dpadPointer, { type: 'button', bit: DPAD_BITS[dir], el: dpadEls[dir] });
      else pointers.delete(dpadPointer);
    }
    if (dir && dpadEls[dir]) { dpadEls[dir].classList.add('on'); vibrate(8); }
    recomputeButtons();
    sendNow();
  }
  dpad.addEventListener('pointerdown', function (e) {
    if (editing) return;
    if (dpadPointer !== null) return;
    if (e.button !== undefined && e.button !== 0) return;
    e.preventDefault(); e.stopPropagation();
    blurActive();
    dpadPointer = e.pointerId;
    try { dpad.setPointerCapture(e.pointerId); } catch (err) {}
    dpad.classList.add('on');
    setDpadDir(dpadDirAt(e.clientX, e.clientY));
  });
  dpad.addEventListener('pointermove', function (e) {
    if (e.pointerId !== dpadPointer) return;
    e.preventDefault();
    setDpadDir(dpadDirAt(e.clientX, e.clientY));
  });
  function dpadEnd(e) {
    if (e.pointerId !== dpadPointer) return;
    dpadPointer = null;
    dpad.classList.remove('on');
    setDpadDir(null);
  }
  dpad.addEventListener('pointerup', dpadEnd);
  dpad.addEventListener('pointercancel', dpadEnd);
  dpad.addEventListener('lostpointercapture', dpadEnd);
  dpad.addEventListener('contextmenu', function (e) { e.preventDefault(); });

  // ---- sticks: floating origin (+ Honor-of-Kings dynamic follow for left stick), soft radial deadzone, +Y up ----
  var stickResets = [];
  function bindStick(zone, side, hitPad) {
    var knob = zone.querySelector('.stick-knob');
    var activeId = null, originX = 0, originY = 0, radius = 1, offX = 0, offY = 0;
    var followActive = false, homeCx = 0, homeCy = 0, minCx = 0, maxCx = 0, minCy = 0, maxCy = 0;
    function setFollow(fx, fy) {
      zone.style.setProperty('--fx', fx ? (fx.toFixed(1) + 'px') : '0px');
      zone.style.setProperty('--fy', fy ? (fy.toFixed(1) + 'px') : '0px');
    }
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
      var dx = e.clientX - originX, dy = e.clientY - originY;
      var dist = Math.sqrt(dx * dx + dy * dy);
      if (followActive && dist > radius) {
        var nextOx = e.clientX - (dx / dist) * radius;
        var nextOy = e.clientY - (dy / dist) * radius;
        originX = Math.max(minCx, Math.min(maxCx, nextOx));
        originY = Math.max(minCy, Math.min(maxCy, nextOy));
        setFollow(originX - homeCx, originY - homeCy);
        dx = e.clientX - originX;
        dy = e.clientY - originY;
      }
      var nx = dx / radius, ny = dy / radius;
      var m = Math.sqrt(nx * nx + ny * ny);
      if (m > 1) { nx /= m; ny /= m; }
      apply(nx, ny);
    }
    function end(e) {
      if (e.pointerId !== activeId) return;
      activeId = null;
      followActive = false;
      zone.classList.remove('on');
      knob.style.transform = '';
      if (side === 'L') { setFollow(0, 0); state.lx = 0; state.ly = 0; } else { state.rx = 0; state.ry = 0; }
      queueSend();
    }
    function down(e) {
      if (editing) return;
      if (activeId !== null) return;
      if (e.button !== undefined && e.button !== 0) return;
      e.preventDefault(); e.stopPropagation();
      blurActive();
      activeId = e.pointerId;
      var target = e.currentTarget || zone;
      try { target.setPointerCapture(e.pointerId); } catch (err) {}
      if (side === 'L' && cfg.stickFollow) {
        setFollow(0, 0);
        var rect = zone.getBoundingClientRect();
        var sRect = stage.getBoundingClientRect();
        var halfW = rect.width / 2, halfH = rect.height / 2;
        homeCx = rect.left + halfW; homeCy = rect.top + halfH;
        radius = rect.width * 0.36;
        minCx = sRect.left + halfW + 4;
        maxCx = Math.max(minCx, sRect.left + sRect.width * 0.48 - halfW);
        minCy = sRect.top + 52 + halfH;
        maxCy = Math.max(minCy, sRect.bottom - halfH - 4);
        originX = Math.max(minCx, Math.min(maxCx, e.clientX));
        originY = Math.max(minCy, Math.min(maxCy, e.clientY));
        offX = 0; offY = 0;
        followActive = true;
        zone.classList.add('on');
        setFollow(originX - homeCx, originY - homeCy);
        move(e);
        return;
      }
      followActive = false;
      zone.classList.add('on');
      var r = zone.getBoundingClientRect();
      var cx = r.left + r.width / 2, cy = r.top + r.height / 2;
      radius = r.width * 0.34;
      var lim = Math.max(0, r.width / 2 - radius * 0.55);
      var ox = e.clientX - cx, oy = e.clientY - cy, d = Math.sqrt(ox * ox + oy * oy);
      if (d > lim) { ox = ox * lim / d; oy = oy * lim / d; }
      originX = cx + ox; originY = cy + oy; offX = ox; offY = oy;
      move(e);
    }
    var targets = hitPad ? [zone, hitPad] : [zone];
    for (var ti = 0; ti < targets.length; ti++) {
      targets[ti].addEventListener('pointerdown', down);
      targets[ti].addEventListener('pointermove', move);
      targets[ti].addEventListener('pointerup', end);
      targets[ti].addEventListener('pointercancel', end);
      targets[ti].addEventListener('lostpointercapture', end);
      targets[ti].addEventListener('contextmenu', function (e) { e.preventDefault(); });
    }
    stickResets.push(function () {
      activeId = null;
      followActive = false;
      zone.classList.remove('on');
      knob.style.transform = '';
      if (side === 'L') { setFollow(0, 0); state.lx = 0; state.ly = 0; } else { state.rx = 0; state.ry = 0; }
    });
  }
  bindStick($('#stickL'), 'L', $('#stickLPad'));
  bindStick($('#stickR'), 'R');

  // ---- drag-to-reposition controls in edit mode ----
  for (var di = 0; di < dragEls.length; di++) {
    (function (el) {
      var key = el.getAttribute('data-drag');
      var dragId = null, startX = 0, startY = 0, baseDx = 0, baseDy = 0, baseLeft = 0, baseTop = 0, boxW = 0, boxH = 0, stageRect = null;
      el.addEventListener('pointerdown', function (e) {
        if (!editing) return;
        if (dragId !== null) return;
        if (e.button !== undefined && e.button !== 0) return;
        e.preventDefault(); e.stopPropagation();
        blurActive();
        dragId = e.pointerId;
        try { el.setPointerCapture(e.pointerId); } catch (err) {}
        el.classList.add('dragging');
        stageRect = stage.getBoundingClientRect();
        var rect = el.getBoundingClientRect();
        boxW = rect.width; boxH = rect.height;
        var cur = (posStore[layoutKey()] || {})[key];
        baseDx = cur ? (cur.x / 100) * stageRect.width : 0;
        baseDy = cur ? (cur.y / 100) * stageRect.height : 0;
        baseLeft = rect.left - baseDx;
        baseTop = rect.top - baseDy;
        startX = e.clientX; startY = e.clientY;
      });
      el.addEventListener('pointermove', function (e) {
        if (!editing || e.pointerId !== dragId || !stageRect) return;
        e.preventDefault();
        var pad = 6;
        var rawDx = baseDx + (e.clientX - startX);
        var rawDy = baseDy + (e.clientY - startY);
        var minL = stageRect.left + pad, maxL = Math.max(minL, stageRect.right - pad - boxW);
        var minT = stageRect.top + pad, maxT = Math.max(minT, stageRect.bottom - pad - boxH);
        var clampedL = Math.max(minL, Math.min(maxL, baseLeft + rawDx));
        var clampedT = Math.max(minT, Math.min(maxT, baseTop + rawDy));
        var dx = clampedL - baseLeft, dy = clampedT - baseTop;
        var oxPct = stageRect.width > 0 ? Math.round((dx / stageRect.width) * 10000) / 100 : 0;
        var oyPct = stageRect.height > 0 ? Math.round((dy / stageRect.height) * 10000) / 100 : 0;
        var lk = layoutKey();
        if (!posStore[lk]) posStore[lk] = {};
        posStore[lk][key] = { x: oxPct, y: oyPct };
        el.style.setProperty('--ox', oxPct + 'vw');
        el.style.setProperty('--oy', oyPct + 'vh');
      });
      function dragEnd(e) {
        if (e.pointerId !== dragId) return;
        dragId = null;
        stageRect = null;
        el.classList.remove('dragging');
        savePos();
      }
      el.addEventListener('pointerup', dragEnd);
      el.addEventListener('pointercancel', dragEnd);
      el.addEventListener('lostpointercapture', dragEnd);
    })(dragEls[di]);
  }

  function releaseAll() {
    pointers.forEach(function (p) { if (p.el) p.el.classList.remove('on'); });
    pointers.clear();
    dpadPointer = null;
    if (dpadDir && dpadEls[dpadDir]) dpadEls[dpadDir].classList.remove('on');
    dpadDir = null;
    dpad.classList.remove('on');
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
  function showBanner(text, cls) { banner.textContent = text; banner.className = 'banner ' + (cls || ''); connEl.classList.add('hidden'); }
  function hideBanner() { banner.className = 'banner hidden'; connEl.classList.remove('hidden'); }
  function updateBadge(n) {
    if (n >= 1 && n <= 8) {
      badge.textContent = 'P' + n;
      var c = SLOT_COLORS[n - 1];
      badge.style.background = c;
      badge.style.color = '#101014';
      badge.style.boxShadow = 'inset 0 1px 0 rgba(255,255,255,.35), 0 0 14px ' + c;
    } else {
      badge.textContent = 'P–';
      badge.style.background = '#2a2e36';
      badge.style.color = '#fff';
      badge.style.boxShadow = 'inset 0 1px 0 rgba(255,255,255,.22), 0 0 0 1px rgba(255,255,255,.08)';
    }
  }
  function sendState() {
    if (editing) return;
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
  function reconnectNow() {
    manualStop = false; reconnectAttempt = 0; hideGate();
    if (ws && ws.readyState === 1) { sendJoin(); } else { connect(); }
  }
  gateRetry.addEventListener('click', reconnectNow);
  $('#btnReconnect').addEventListener('click', function () { tune.classList.add('hidden'); reconnectNow(); });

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
    tune.classList.add('hidden');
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
