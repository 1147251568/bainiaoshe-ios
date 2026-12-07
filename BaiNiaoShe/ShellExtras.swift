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
            'html.bns-r-open #nrCloseBtn{top:calc(var(--bns-island) / 2 - 22px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-stage{padding-top:0px !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-stage.mode-paged .mreader-page-card{padding-top:0px !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-brightness-veil{top:0px !important;bottom:0px !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-top-hud{top:calc(var(--bns-island) + 4px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-page-badge{top:calc(var(--bns-island) + 52px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-aa-popover{top:calc(var(--bns-island) + 4px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-modal-header{padding-top:calc(var(--bns-island) + 6px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-modal-close-circle{top:calc(var(--bns-island) + 4px) !important;}',
            'html.bns-r-open #mangaReaderOverlay .mreader-modal-body{padding-top:calc(var(--bns-island) + 66px) !important;}',
            'html.bns-r-open :is(#pwa-barsample,#pwa-safepill,#pwa-botpill,#pwa-pocket-veil){display:none !important;}'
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
          }

          tick();
          setInterval(tick, 350);
        })();
        """#
    }
}
