import Foundation
import WebKit

/// 阅读器体验补丁：灵动岛/刘海安全区适配（小说顶栏 & 漫画阅读器）+ 漫画阅读状态栏配色。
/// 全部靠注入 CSS/JS 完成，不改站点源码；在站点自身布局之上做增量偏移。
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
          // 站点把阅读器顶部内边距写死成 42px（iPhone X 时代的状态栏高度），
          // 这里用 env(safe-area-inset-top) 求差值，把顶栏/正文整体压到灵动岛下方。
          var CSS_TEXT = [
            'html.is-real-phone{--bns-extra:max(0px, calc(env(safe-area-inset-top, 42px) - 42px));}',
            'html.is-real-phone .nr-top-bar,html.is-real-phone .nr-leaf-top{height:calc(64px + var(--bns-extra)) !important;padding-top:calc(42px + var(--bns-extra)) !important;}',
            'html.is-real-phone #mangaReaderOverlay.open{top:0 !important;bottom:0 !important;height:auto !important;}',
            'html.is-real-phone #mangaReaderOverlay .mreader-top-hud{top:calc(41px + var(--bns-extra)) !important;}',
            'html.is-real-phone #mangaReaderOverlay .mreader-page-badge{top:calc(103px + var(--bns-extra)) !important;}',
            'html.is-real-phone #mangaReaderOverlay .mreader-aa-popover{top:calc(41px + var(--bns-extra)) !important;}',
            'html.is-real-phone #mangaReaderOverlay .mreader-modal-header{padding-top:calc(41px + var(--bns-extra)) !important;}',
            'html.is-real-phone #mangaReaderOverlay .mreader-modal-close-circle{top:calc(42px + var(--bns-extra)) !important;}',
            'html.is-real-phone #mangaReaderOverlay .mreader-modal-body{padding-top:calc(109px + var(--bns-extra)) !important;}',
            'html.is-real-phone #mangaReaderOverlay .mreader-stage.mode-paged .mreader-page-card{padding-top:calc(33px + var(--bns-extra)) !important;}',
            'html.is-real-phone #mangaReaderOverlay .mreader-stage:not(.mode-paged){padding-top:calc(33px + var(--bns-extra)) !important;}'
          ].join('\n');

          function injectStyle() {
            if (document.getElementById(CSS_ID)) { return; }
            var s = document.createElement('style');
            s.id = CSS_ID;
            s.textContent = CSS_TEXT;
            (document.head || document.documentElement).appendChild(s);
          }

          // 个别 WKWebView 里 env(safe-area-inset-top) 会返回 0，按屏幕高度兜底（852/874/932/956 都是 59pt 灵动岛机型）。
          function safeExtraPx() {
            var probe = document.createElement('div');
            probe.style.cssText = 'position:absolute;left:-9999px;top:0;width:1px;height:var(--bns-extra,0px);pointer-events:none;';
            document.documentElement.appendChild(probe);
            var px = probe.getBoundingClientRect().height;
            probe.parentNode.removeChild(probe);
            return px || 0;
          }

          function ensureExtra() {
            if (safeExtraPx() > 0.5) { return; }
            var h = Math.max(window.screen ? screen.height : 0, window.innerHeight || 0);
            if (h === 852 || h === 874 || h === 932 || h === 956) {
              document.documentElement.style.setProperty('--bns-extra', '17px');
            }
          }

          function mangaOpen() {
            var m = document.getElementById('mangaReaderOverlay');
            return !!(m && m.classList.contains('open'));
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

          // 漫画阅读器是白底，页面顶部留白 50px 左右，状态栏必须用深色字，否则白字看不见。
          var barSaved = null;
          var wasOpen = false;

          function tick() {
            injectStyle();
            ensureExtra();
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
          setInterval(tick, 600);
        })();
        """#
    }
}
