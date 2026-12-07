import Foundation
import WebKit

/// 阅读器体验补丁：真全屏（隐藏状态栏 / 去掉顶部残留空条）+ 漫画阅读状态栏配色。
/// 全部靠注入 CSS/JS 完成，不改站点源码。
///
/// 站点给阅读器浮层加了 13.9px 的 border-top（模拟状态栏占位），并把浮层 top 设成
/// --overlay-top（隐藏状态栏后仍会剩几到十几 pt）；另外还有一条 PWA 取色条
/// `#pwa-safepill / #pwa-barsample`（height:6px、fixed、z-index:2147483647），
/// 站点用 `:has(#novelReaderOverlay.open) … { background:#fefcf5 }` 把它刷成米色，
/// 压在浮层最上层——这才是那条怎么都去不掉的浅色横条。
/// 1.0.14 起阅读态直接隐藏取色条，同时保留浮层贴顶的 CSS + JS 硬修正：
///   1) 直接给浮层写 inline !important 的 top:0 / border-top-width:0；
///   2) 量出浮层离屏幕顶还剩多少，用负 margin-top 顶上去；
///   3) 把 html/body 背景临时改成阅读器底色，任何残余缝隙都不会露出页面底色。
/// 1.0.18 起改成全局隐藏：详情页、弹层压暗时同一条白条也会露出来。
/// 1.0.20 起详情卡片直接拉成整屏（去掉 16px 边距 / 60pt 顶部 / 圆角），内容用 padding 补回原位。
extension ShellViewController {

    static func installReaderExtras(on controller: WKUserContentController) {
        installReaderGreenTheme(on: controller)
        controller.addUserScript(
            WKUserScript(
                source: readerLayoutScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )

        // 站点新版阅读器换成三页滑移且没有过渡动画，单独挂一层折页动画覆盖。
        controller.addUserScript(
            WKUserScript(
                source: readerFoldScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )
    }

    static var readerLayoutScript: String {
        #"""
        (function () {
          if (window.__bnsLayoutInit) { return; }
          window.__bnsLayoutInit = true;

          var CSS_ID = 'bns-layout-style';
          var CSS_TEXT = [
            'html.is-real-phone{--bns-extra:max(0px, calc(env(safe-area-inset-top, 42px) - 42px));}',
            'html.bns-r-open{--bns-island:max(47px, env(safe-area-inset-top, 47px));}',
            'html.is-real-phone .novel-reader-overlay.open,html.is-real-phone #mangaReaderOverlay.open{top:0px !important;border-top-width:0px !important;}',
            'html.is-real-phone .novel-reader-overlay.open{bottom:auto !important;height:100vh !important;}',
            'html.is-real-phone #mangaReaderOverlay.open{bottom:0px !important;height:auto !important;}',
            'html.bns-r-open .nr-top-bar,html.bns-r-open .nr-leaf-top{height:calc(var(--bns-island) + 8px) !important;padding-top:var(--bns-island) !important;}',
            'html.bns-r-open #nrCloseBtn{top:calc(var(--bns-island) - 10px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-stage{padding-top:0px !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-stage.mode-paged .mreader-page-card{padding-top:0px !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-brightness-veil{top:0px !important;bottom:0px !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-top-hud{top:calc(var(--bns-island) + 4px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-page-badge{top:calc(var(--bns-island) + 52px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-aa-popover{top:calc(var(--bns-island) + 4px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-modal-header{padding-top:calc(var(--bns-island) + 6px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-modal-close-circle{top:calc(var(--bns-island) + 4px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-modal-body{padding-top:calc(var(--bns-island) + 66px) !important;}',
            'html.bns-r-open :is(#pwa-barsample,#pwa-safepill,#pwa-botpill,#pwa-pocket-veil){display:none !important;}',
            ':is(#pwa-safepill,#pwa-safepill-dim,#pwa-barsample,#pwa-botpill,#pwa-pocket-veil){display:none !important;}'
          ].join('\n');

          function injectStyle() {
            if (document.getElementById(CSS_ID)) { return; }
            var s = document.createElement('style');
            s.id = CSS_ID;
            s.textContent = CSS_TEXT;
            (document.head || document.documentElement).appendChild(s);
          }

          function mangaOpen() {
            var m = document.getElementById('mangaReaderOverlay');
            return !!(m && m.classList.contains('open'));
          }

          // 阅读器（小说/漫画）打开时上报原生，壳里隐藏系统状态栏，进入沉浸式全屏。
          function readerMode() {
            if (mangaOpen()) { return 'manga'; }
            var n = document.querySelector('.novel-reader-overlay.open');
            return n ? 'novel' : 'none';
          }

          var lastMode = null;
          var sysTopPinned = false;

          function reportReader(mode) {
            if (mode === lastMode) { return; }
            lastMode = mode;
            try {
              window.webkit.messageHandlers.jmsBridge.postMessage({ type: 'reader', mode: mode });
            } catch (e) {}
          }

          // 状态栏一隐藏，个别机型 env(safe-area-inset-top) 会掉成 0，页面整体上移；
          // 阅读时把隐藏前的 --sys-top 固定住，退出时还原，避免布局跳动。
          function pinSysTop(on) {
            var root = document.documentElement;
            if (on) {
              if (!window.__bnsSysTopPx) {
                var pad = parseFloat(getComputedStyle(document.body).paddingTop) || 0;
                if (pad >= 20) { window.__bnsSysTopPx = pad; }
              }
              if (window.__bnsSysTopPx && !sysTopPinned) {
                root.style.setProperty('--sys-top', window.__bnsSysTopPx + 'px');
                sysTopPinned = true;
              }
            } else if (sysTopPinned) {
              root.style.removeProperty('--sys-top');
              sysTopPinned = false;
            }
          }

          // ---------- 阅读器贴顶硬修正 ----------
          var hardEl = null;

          function restoreOverlay(el) {
            if (!el) { return; }
            ['top', 'border-top-width', 'margin-top'].forEach(function (k) {
              el.style.removeProperty(k);
            });
            document.documentElement.style.removeProperty('background');
            document.body.style.removeProperty('background');
          }

          function hardenReader() {
            var el = null;
            if (mangaOpen()) {
              el = document.getElementById('mangaReaderOverlay');
            } else {
              var n = document.querySelector('.novel-reader-overlay.open');
              if (n) { el = n; }
            }
            if (!el) {
              if (hardEl) { restoreOverlay(hardEl); hardEl = null; }
              return;
            }
            if (hardEl !== el) {
              restoreOverlay(hardEl);
              hardEl = el;
            }
            el.style.setProperty('top', '0px', 'important');
            el.style.setProperty('border-top-width', '0px', 'important');
            var gap = el.getBoundingClientRect().top;
            if (gap > 0.6) {
              var cur = parseFloat(el.style.getPropertyValue('margin-top')) || 0;
              el.style.setProperty('margin-top', (cur - gap) + 'px', 'important');
            }
            var bg = getComputedStyle(el).backgroundColor;
            if (bg && bg !== 'rgba(0, 0, 0, 0)' && bg !== 'transparent') {
              document.documentElement.style.setProperty('background', bg);
              document.body.style.setProperty('background', bg);
            }
          }

          function currentBarDark() {
            var root = document.documentElement;
            var attr = root.getAttribute('data-ios-bar-dark');
            if (attr === '1') { return true; }
            return attr === null && root.getAttribute('data-theme') === 'dark';
          }

          function postBar(dark) {
            try { window.webkit.messageHandlers.jmsBridge.postMessage({ type: 'bar', dark: !!dark }); } catch (e) {}
          }

          // ---------- 详情页整屏铺满 ----------
          // 站点把详情卡片做成「16px 边距 + 60pt 顶部 + 32px 圆角」的苹果式浮层，
          // 这里直接把卡片拉到整屏，再用 padding-top / sticky top 把内容按原位补回去。
          var detailApplied = false;

          function detailFullBleed() {
            var card = document.getElementById('appleDetailCard');
            if (!card) { return; }
            var bd = document.getElementById('detailBackdrop');
            var open = !!(bd && bd.classList.contains('open') && !card.classList.contains('is-closing'));
            var bar = card.querySelector('.detail-sticky-bar');
            if (!open) {
              if (detailApplied) {
                card.style.removeProperty('clip-path');
                card.style.removeProperty('translate');
                card.style.removeProperty('padding-top');
                card.style.removeProperty('background-color');
                if (bar) { bar.style.removeProperty('top'); bar.style.removeProperty('padding-top'); }
                detailApplied = false;
              }
              return;
            }
            if (!detailApplied) {
              var r0 = card.getBoundingClientRect();
              card.dataset.bnsTop = String(Math.round(r0.top));
              detailApplied = true;
              card.style.setProperty('clip-path', 'inset(0px)', 'important');
              card.style.setProperty('translate', 'none', 'important');
              if (bar) {
                var safe = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--sys-top')) || 47;
                bar.style.setProperty('top', Math.round(safe - r0.top) + 'px', 'important');
                bar.style.setProperty('padding-top', '12px', 'important');
              }
            }
            var t = parseInt(card.dataset.bnsTop || '0', 10) || 0;
            if (card.style.getPropertyValue('padding-top') !== (t + 'px')) {
              card.style.setProperty('padding-top', t + 'px', 'important');
            }
            // 卡片本体是透明的（米色/主色来自 hero 子元素），铺满后顶部会露出下层的首页，
            // 所以把卡片自己的底色设成作品主色，正文区由 .detail-white-body 盖住。
            var theme = (getComputedStyle(card).getPropertyValue('--theme-bg') || '').trim();
            if (theme && card.style.getPropertyValue('background-color') !== theme) {
              card.style.setProperty('background-color', theme, 'important');
            }
          }

          var barSaved = null;
          var wasOpen = false;

          function tick() {
            injectStyle();
            var mode = readerMode();
            document.documentElement.classList.toggle('bns-r-open', mode !== 'none');
            reportReader(mode);
            pinSysTop(mode !== 'none');
            hardenReader();
            var open = mangaOpen();
            if (open) {
              if (!wasOpen) { barSaved = currentBarDark(); }
              postBar(false);
            } else if (wasOpen) {
              if (barSaved !== null) { postBar(barSaved); }
              barSaved = null;
            }
            wasOpen = open;
            detailFullBleed();
          }

          tick();
          setInterval(tick, 350);
        })();
        """#
    }

    /// 阅读器折页动画：监听左右点按翻页，用旧页快照做一次卷页覆盖，补回仿真翻书手感。
    static var readerFoldScript: String {
        #"""
        (function () {
          if (window.__bnsFoldInit) { return; }
          window.__bnsFoldInit = true;

          var CSS_ID = 'bns-fold-style';
          var CSS_TEXT = [
            '#bnsFold{position:absolute;inset:0;z-index:45;pointer-events:none;overflow:hidden;display:none;}',
            '#bnsFold.on{display:block;}',
            '#bnsFoldOut{position:absolute;inset:0;overflow:hidden;will-change:clip-path,transform;}',
            '#bnsFoldOut>.nr-turn-top-leaf{position:absolute !important;inset:0 !important;transform:none !important;transition:none !important;}',
            '#bnsFoldOut .nr-page-counter{display:none !important;}',
            '#bnsFoldBack{position:absolute;top:0;bottom:0;left:0;width:0;opacity:0;pointer-events:none;background-color:var(--nr-bg,#fffcf4);background-image:linear-gradient(90deg,rgba(0,0,0,.16),rgba(0,0,0,.03) 16%,rgba(255,255,255,.5) 38%,rgba(0,0,0,.02) 62%,rgba(0,0,0,.14) 88%,rgba(0,0,0,.2)),linear-gradient(180deg,rgba(0,0,0,.05),rgba(0,0,0,0) 12%,rgba(0,0,0,0) 86%,rgba(0,0,0,.07));border-radius:18px 0 0 18px / 46% 0 0 46%;box-shadow:-18px 0 32px rgba(0,0,0,.20),inset 14px 0 22px rgba(255,255,255,.18);}',
            '#bnsFoldShadow{position:absolute;top:0;bottom:0;left:0;width:0;opacity:0;pointer-events:none;background:linear-gradient(90deg,rgba(0,0,0,.30),rgba(0,0,0,.10) 42%,rgba(0,0,0,0));}'
          ].join('\n');

          var layer, out, backEl, shadowEl;
          var state = { p: 0, dir: 'next', raf: 0, on: false };
          var dbgStat = { down: 0, up: 0, play: 0, ov: 0, lay: 0 };
          var dbgEl = null;

          function dbgShow() {
            var r = reader();
            var on = !!(r && r.classList.contains('open') && window.__bnsFoldDebug !== false);
            if (!on) { if (dbgEl) { dbgEl.style.display = 'none'; } return; }
            if (!dbgEl || !dbgEl.isConnected) {
              dbgEl = document.createElement('div');
              dbgEl.id = 'bnsFoldDbg';
              dbgEl.style.cssText = 'position:fixed;left:6px;bottom:10px;z-index:2147483000;pointer-events:none;font:10px/1.45 -apple-system,sans-serif;color:rgba(0,0,0,.62);background:rgba(255,255,255,.78);padding:3px 6px;border-radius:5px;';
              document.body.appendChild(dbgEl);
            }
            dbgEl.style.display = 'block';
            dbgEl.textContent = 'fold rdy:' + (ready() ? 1 : 0) + ' ov:' + dbgStat.ov + ' lay:' + dbgStat.lay + ' d:' + dbgStat.down + ' u:' + dbgStat.up + ' p:' + dbgStat.play + ' on:' + (state.on ? 1 : 0);
          }
          var press = { active: false, x0: 0, y0: 0, t0: 0, node: null, idx0: -1 };

          function pressPoint(e) {
            var t = e.touches && e.touches[0];
            if (!t && e.changedTouches) { t = e.changedTouches[0]; }
            return t || e;
          }

          function installStyle() {
            if (document.getElementById(CSS_ID)) { return; }
            var s = document.createElement('style');
            s.id = CSS_ID;
            s.textContent = CSS_TEXT;
            (document.head || document.documentElement).appendChild(s);
          }

          function reader() { return document.getElementById('novelReaderOverlay'); }
          function ready() {
            var r = reader();
            return !!(r && r.classList.contains('open') && !r.classList.contains('is-scroll-mode') && !r.classList.contains('is-loading'));
          }
          function width() { var r = reader(); return (r && r.clientWidth) || 393; }

          function ensureLayer() {
            var ov = document.getElementById('nrTurnOverlay') || reader();
            if (!ov) { return false; }
            if (!layer || !layer.isConnected) {
              layer = document.createElement('div');
              layer.id = 'bnsFold';
              out = document.createElement('div');
              out.id = 'bnsFoldOut';
              backEl = document.createElement('div');
              backEl.id = 'bnsFoldBack';
              shadowEl = document.createElement('div');
              shadowEl.id = 'bnsFoldShadow';
              layer.appendChild(out);
              ov.appendChild(layer);
              ov.appendChild(backEl);
              ov.appendChild(shadowEl);
            }
            return true;
          }

          function slotX(el) {
            var m = /translate3d\(\s*(-?[\d.]+)px/.exec(el.style.transform || '');
            return m ? parseFloat(m[1]) : 0;
          }

          function currentSlot() {
            var slots = ['nrSlot0', 'nrSlot1', 'nrSlot2'];
            for (var i = 0; i < slots.length; i++) {
              var el = document.getElementById(slots[i]);
              if (el && Math.abs(slotX(el)) < 2) { return el; }
            }
            return document.getElementById('nrSlot1');
          }

          function pageIndex() {
            var el = currentSlot();
            var c = el && el.querySelector('.nr-page-counter');
            var m = c && /(\d+)\s*\//.exec(c.textContent || '');
            return m ? parseInt(m[1], 10) : -1;
          }

          function clonePage(el) {
            if (!el) { return null; }
            var c = el.cloneNode(true);
            c.removeAttribute('id');
            c.style.transform = 'none';
            c.style.transition = 'none';
            Array.prototype.forEach.call(c.querySelectorAll('[id]'), function (e) { e.removeAttribute('id'); });
            return c;
          }

          function apply(p) {
            if (!out || !backEl || !shadowEl) { return; }
            p = Math.max(0, Math.min(1, p));
            state.p = p;
            var w = width();
            var fold = w * (1 - p);
            var turned = (w - fold) * 0.62;

            if (state.dir === 'next') {
              out.style.transform = 'none';
              out.style.clipPath = p <= 0.002 ? 'none' : 'inset(0px ' + (w - fold).toFixed(1) + 'px 0px 0px)';
              if (p <= 0.002 || p >= 0.985) {
                backEl.style.opacity = '0';
                shadowEl.style.opacity = '0';
              } else {
                backEl.style.opacity = '1';
                backEl.style.width = turned.toFixed(1) + 'px';
                backEl.style.left = (fold - turned).toFixed(1) + 'px';
                shadowEl.style.opacity = (Math.sin(Math.PI * p) * 0.62).toFixed(3);
                shadowEl.style.left = fold.toFixed(1) + 'px';
                shadowEl.style.width = Math.min(96, w * 0.26).toFixed(1) + 'px';
              }
            } else {
              out.style.clipPath = 'none';
              out.style.transform = 'translateX(' + ((1 - p) * w).toFixed(1) + 'px)';
              backEl.style.opacity = '0';
              if (p <= 0.002 || p >= 0.985) {
                shadowEl.style.opacity = '0';
              } else {
                shadowEl.style.opacity = (Math.sin(Math.PI * p) * 0.55).toFixed(3);
                shadowEl.style.left = (p * w).toFixed(1) + 'px';
                shadowEl.style.width = Math.min(96, w * 0.26).toFixed(1) + 'px';
              }
            }
          }

          function play(dir, node) {
            if (!node || !ensureLayer()) { return; }
            dbgStat.play++;
            state.dir = dir;
            state.on = true;
            out.innerHTML = '';
            out.appendChild(node);
            out.style.clipPath = 'none';
            out.style.transform = 'none';
            layer.classList.add('on');
            apply(0);
            var from = 0, t0 = performance.now(), dur = 340;
            cancelAnimationFrame(state.raf);
            function frame(now) {
              var t = Math.min(1, (now - t0) / dur);
              var k = t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
              apply(from + k);
              if (t < 1) { state.raf = requestAnimationFrame(frame); }
              else { finish(); }
            }
            state.raf = requestAnimationFrame(frame);
          }

          function finish() {
            state.on = false;
            cancelAnimationFrame(state.raf);
            if (layer) { layer.classList.remove('on'); }
            if (out) { out.innerHTML = ''; }
            if (backEl) { backEl.style.opacity = '0'; }
            if (shadowEl) { shadowEl.style.opacity = '0'; }
          }

          function interactive(t) {
            if (!t || !t.closest) { return false; }
            return !!t.closest('button, a, input, textarea, select, .nr-hl-popover, .nr-theme-sheet, .nr-note-modal, .nr-sub-backdrop, .nr-full-modal, .nr-toc-modal, .nr-highlight-bar, .nr-pill');
          }

          function startPress(x, y, target) {
            dbgStat.down++;
            if (press.active) { return; }
            if (!ready() || interactive(target)) { return; }
            press.active = true;
            press.x0 = x;
            press.y0 = y;
            press.t0 = performance.now();
            press.node = clonePage(currentSlot());
            press.idx0 = pageIndex();
          }

          function endPress(x, y) {
            dbgStat.up++;
            if (!press.active) { return; }
            press.active = false;
            var dx = Math.abs(x - press.x0);
            var dy = Math.abs(y - press.y0);
            var dt = performance.now() - press.t0;
            var node = press.node;
            press.node = null;
            if (!node || dx > 16 || dy > 16 || dt > 900) { return; }
            var w = width();
            if (x > w * 0.34 && x < w * 0.66) { return; }
            if (state.on) { finish(); }
            play(x > w / 2 ? 'next' : 'prev', node);
          }

          installStyle();
          // 站点在 touchstart 里 preventDefault 时，iOS 可能不再派发 pointerup，
          // 所以 pointer 与 touch 两套都挂，靠 press.active 去重。
          document.addEventListener('pointerdown', function (e) { startPress(e.clientX, e.clientY, e.target); }, true);
          document.addEventListener('pointerup', function (e) { endPress(e.clientX, e.clientY); }, true);
          document.addEventListener('touchstart', function (e) { var t = pressPoint(e); startPress(t.clientX, t.clientY, e.target); }, { capture: true, passive: true });
          document.addEventListener('touchend', function (e) { var t = pressPoint(e); endPress(t.clientX, t.clientY); }, { capture: true, passive: true });
          document.addEventListener('pointercancel', function () {
            setTimeout(function () { press.active = false; press.node = null; }, 1200);
          }, true);
          setInterval(function () {
            installStyle();
            if (!state.on) { dbgStat.lay = ensureLayer() ? 1 : 0; }
            dbgShow();
          }, 900);

          window.__bnsFoldState = function () { return { on: state.on, p: state.p, dir: state.dir, dbg: dbgStat }; };
        })();
        """#
    }
}
