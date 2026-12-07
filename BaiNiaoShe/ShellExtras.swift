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
/// 1.0.22 起详情页把站点整体上移的舞台拉回 0，卡片去掉 translate/圆角/边距，内容贴到屏幕顶。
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

        // 站点阅读器换页是瞬切且没有过渡，单独挂一层折页动画覆盖。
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
          // 站点把「舞台」整体上移 -safe（卡片靠 translate 60px 露出背后一缝），
          // 这里把舞台拉回 0、卡片去掉 translate / 圆角 / 16px 边距，内容直接贴到屏幕顶。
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
                card.style.removeProperty('width');
                card.style.removeProperty('height');
                var h0 = card.querySelector('.detail-colored-hero');
                if (h0) { h0.style.removeProperty('margin-top'); }
                card.style.removeProperty('background-color');
                var st0 = card.parentElement;
                if (st0) { st0.style.removeProperty('top'); st0.style.removeProperty('height'); }
                if (bar) { bar.style.removeProperty('top'); bar.style.removeProperty('padding-top'); }
                detailApplied = false;
              }
              return;
            }
            if (!detailApplied) {
              detailApplied = true;
              var stage = card.parentElement;
              if (stage) {
                stage.style.setProperty('top', '0px', 'important');
                stage.style.setProperty('height', '100vh', 'important');
              }
              card.style.setProperty('clip-path', 'inset(0px)', 'important');
              card.style.setProperty('translate', 'none', 'important');
              var safe = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--sys-top')) || 47;
              card.style.setProperty('padding-top', '0px', 'important');
              card.style.setProperty('width', '100%', 'important');
              card.style.setProperty('height', '100vh', 'important');
              // 顶部留 12px 给封面别贴到灵动岛上（hero 背景透明，看起来仍是整片主色）
              var hero = card.querySelector('.detail-colored-hero');
              if (hero) { hero.style.setProperty('margin-top', '12px', 'important'); }
              if (bar) {
                bar.style.setProperty('top', Math.round(safe) + 'px', 'important');
                bar.style.setProperty('padding-top', '0px', 'important');
              }
            }
            // 卡片本体是透明的（主色来自 hero 子元素），铺满后顶部会露出下层的首页，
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

    /// 阅读器折页动画：站点换页是瞬切（transition:all 0s），这里在「页面内容发生变化」的那一刻
    /// 用上一页快照做一次卷页覆盖；按下就先冻结上一页，肉眼看到的是抬手就翻。
    static var readerFoldScript: String {
        #"""
        (function () {
          if (window.__bnsFoldInit) { return; }
          window.__bnsFoldInit = true;

          var CSS_ID = 'bns-fold-style';
          var CSS_TEXT = [
            '#bnsFold{position:absolute;inset:0;z-index:45;pointer-events:none;overflow:hidden;display:block;visibility:hidden;}',
            '#bnsFold.on{visibility:visible;}',
            '#bnsFoldOut{position:absolute;inset:0;overflow:hidden;will-change:clip-path,transform;}',
            '#bnsFoldOut>.nr-turn-top-leaf{position:absolute !important;inset:0 !important;transform:none !important;transition:none !important;}',
            '#bnsFoldOut .nr-page-counter{display:none !important;}',
            '#bnsFoldBack{position:absolute;top:0;bottom:0;left:0;width:0;opacity:0;pointer-events:none;background-color:var(--nr-bg,#fffcf4);background-image:linear-gradient(90deg,rgba(0,0,0,.16),rgba(0,0,0,.03) 16%,rgba(255,255,255,.5) 38%,rgba(0,0,0,.02) 62%,rgba(0,0,0,.14) 88%,rgba(0,0,0,.2)),linear-gradient(180deg,rgba(0,0,0,.05),rgba(0,0,0,0) 12%,rgba(0,0,0,0) 86%,rgba(0,0,0,.07));border-radius:18px 0 0 18px / 46% 0 0 46%;box-shadow:-18px 0 32px rgba(0,0,0,.20),inset 14px 0 22px rgba(255,255,255,.18);}',
            '#bnsFoldShadow{position:absolute;top:0;bottom:0;left:0;width:0;opacity:0;pointer-events:none;background:linear-gradient(90deg,rgba(0,0,0,.30),rgba(0,0,0,.10) 42%,rgba(0,0,0,0));}'
          ].join('\n');

          var layer, out, backEl, shadowEl;
          var state = { p: 0, dir: 'next', raf: 0, on: false };
          var dbg = { turns: 0, play: 0, snap: 0 };
          var dbgEl = null;
          var snap = null, snapAt = 0;
          var lastSig = '', lastPct = NaN, lastX = -1, lastXT = 0;
          var armed = false, armedAt = 0;

          function dbgShow() {
            var on = !!(reader() && reader().classList.contains('open') && window.__bnsFoldDebug !== false);
            if (!on) { if (dbgEl) { dbgEl.style.display = 'none'; } return; }
            if (!dbgEl || !dbgEl.isConnected) {
              dbgEl = document.createElement('div');
              dbgEl.id = 'bnsFoldDbg';
              dbgEl.style.cssText = 'position:fixed;left:6px;bottom:10px;z-index:2147483000;pointer-events:none;font:10px/1.45 -apple-system,sans-serif;color:rgba(0,0,0,.62);background:rgba(255,255,255,.78);padding:3px 6px;border-radius:5px;';
              document.body.appendChild(dbgEl);
            }
            dbgEl.style.display = 'block';
            dbgEl.textContent = 'fold rdy:' + (ready() ? 1 : 0) + ' p:' + dbg.play + ' ch:' + dbg.turns + ' on:' + (state.on ? 1 : 0);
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

          function slotX(el) {
            var tr = el.style.transform || '';
            var m = /translate3d\(\s*(-?[\d.]+)px/.exec(tr) || /translateX\(\s*(-?[\d.]+)px/.exec(tr);
            return m ? parseFloat(m[1]) : 0;
          }

          function currentSlot() {
            var ids = ['nrSlot0', 'nrSlot1', 'nrSlot2'];
            for (var i = 0; i < ids.length; i++) {
              var el = document.getElementById(ids[i]);
              if (el && Math.abs(slotX(el)) < 2) { return el; }
            }
            return document.querySelector('#nrTurnOverlay .nr-turn-top-leaf');
          }

          // 换页指纹：正文字 + 页码/百分比。任一变化都说明换页了。
          function pageText() {
            var el = currentSlot();
            var s = el && el.querySelector('.nr-page-sheet');
            var t = s ? s.textContent.trim().slice(0, 160) : '';
            if (!t) { return ''; }
            var c = (el && el.querySelector('.nr-page-counter')) || document.querySelector('.nr-page-counter');
            return t + '#' + (c ? c.textContent.trim() : '');
          }

          function pct() {
            var el = currentSlot();
            var c = el && el.querySelector('.nr-page-counter');
            var m = c && /([\d.]+)\s*%/.exec(c.textContent || '');
            if (m) { return parseFloat(m[1]); }
            var p = c && /(\d+)\s*\/\s*(\d+)/.exec(c.textContent || '');
            return p ? parseInt(p[1], 10) : NaN;
          }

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

          function clonePage(el) {
            if (!el) { return null; }
            var c = el.cloneNode(true);
            c.removeAttribute('id');
            c.style.transform = 'none';
            c.style.transition = 'none';
            Array.prototype.forEach.call(c.querySelectorAll('[id]'), function (e) { e.removeAttribute('id'); });
            return c;
          }

          // 快照提前挂进隐藏层：换页瞬间只切 visibility 就开始播，避免插入大 DOM 造成起手卡顿。
          function takeSnap() {
            if (!ready() || state.on) { return; }
            var n = clonePage(currentSlot());
            if (!n || !ensureLayer()) { return; }
            snap = n;
            out.replaceChildren(n);
            out.style.clipPath = 'none';
            out.style.transform = 'none';
            if (backEl) { backEl.style.opacity = '0'; }
            if (shadowEl) { shadowEl.style.opacity = '0'; }
            snapAt = performance.now();
            dbg.snap++;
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
            dbg.play++;
            state.dir = dir;
            state.on = true;
            if (out.firstChild !== node) { out.replaceChildren(node); }
            out.style.clipPath = 'none';
            out.style.transform = 'none';
            layer.classList.add('on');
            var from = 0.08;
            apply(from);
            var t0 = performance.now(), dur = 320;
            cancelAnimationFrame(state.raf);
            function frame(now) {
              var t = Math.min(1, (now - t0) / dur);
              var k = t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
              apply(from + k * (1 - from));
              if (t < 1) { state.raf = requestAnimationFrame(frame); }
              else { finish(); }
            }
            state.raf = requestAnimationFrame(frame);
          }

          function finish() {
            state.on = false;
            snap = null;
            snapAt = 0;
            cancelAnimationFrame(state.raf);
            if (layer) { layer.classList.remove('on'); }
            if (out) { out.style.clipPath = 'none'; out.style.transform = 'none'; }
            if (backEl) { backEl.style.opacity = '0'; }
            if (shadowEl) { shadowEl.style.opacity = '0'; }
          }

          // 按下就先把上一页冻结在屏幕上，站点换页的瞬间再开始卷，避免先闪一下新页。
          function arm() {
            if (armed || state.on || !ready() || !snap || !ensureLayer()) { return; }
            out.style.clipPath = 'none';
            out.style.transform = 'none';
            if (backEl) { backEl.style.opacity = '0'; }
            if (shadowEl) { shadowEl.style.opacity = '0'; }
            layer.classList.add('on');
            armed = true;
            armedAt = performance.now();
          }

          function disarm() {
            if (!armed) { return; }
            armed = false;
            if (!state.on && layer) { layer.classList.remove('on'); }
          }

          function playTurn() {
            var node = snap;
            snap = null;
            if (!node) { takeSnap(); return; }
            var np = pct();
            var dir;
            if (!isNaN(np) && !isNaN(lastPct) && np !== lastPct) {
              dir = np > lastPct ? 'next' : 'prev';
            } else if (lastX >= 0 && performance.now() - lastXT < 2500) {
              dir = lastX > width() / 2 ? 'next' : 'prev';
            } else {
              dir = 'next';
            }
            lastPct = np;
            armed = false;
            if (state.on) { finish(); }
            play(dir, node);
          }

          var mo = null;
          function observe() {
            if (mo) { return; }
            var ov = document.getElementById('nrTurnOverlay');
            if (!ov) { return; }
            mo = new MutationObserver(function () { setTimeout(poll, 16); });
            mo.observe(ov, { childList: true, subtree: true, characterData: true });
          }

          function poll() {
            installStyle();
            observe();
            if (!ready()) {
              lastSig = '';
              snap = null;
              armed = false;
              state.on = false;
              cancelAnimationFrame(state.raf);
              if (layer) { layer.classList.remove('on'); }
              dbgShow();
              return;
            }
            var t = pageText();
            if (!lastSig) {
              if (t) {
                lastSig = t;
                lastPct = pct();
                if (!snap) { takeSnap(); }
              }
              dbgShow();
              return;
            }
            if (t && t !== lastSig) {
              dbg.turns++;
              lastSig = t;
              playTurn();
            } else if (armed && performance.now() - armedAt > 320) {
              disarm();
            } else if (!armed && !state.on && performance.now() - snapAt > 1500) {
              takeSnap();
            }
            dbgShow();
          }

          // 按下即冻结（位置只用来判断方向，不参与触发）。
          function pressAt(x) {
            lastX = x;
            lastXT = performance.now();
            arm();
          }

          function releaseAt() {
            if (!armed) { return; }
            setTimeout(function () {
              if (armed && !state.on) { disarm(); }
            }, 90);
          }

          document.addEventListener('pointerdown', function (e) { pressAt(e.clientX); }, true);
          document.addEventListener('touchstart', function (e) {
            var t = e.touches && e.touches[0];
            if (t) { pressAt(t.clientX); }
          }, { capture: true, passive: true });
          document.addEventListener('pointerup', function () { releaseAt(); }, true);
          document.addEventListener('touchend', function () { releaseAt(); }, { capture: true, passive: true });

          setTimeout(poll, 200);
          setInterval(poll, 60);

          window.__bnsFoldState = function () { return { on: state.on, p: state.p, dir: state.dir, dbg: dbg }; };
        })();
        """#
    }
}
