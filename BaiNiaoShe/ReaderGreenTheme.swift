import Foundation
import WebKit

/// 轻小说阅读器「护眼绿」主题：在站点主题面板里注入一张绿色卡片，选中后整页换成豆沙绿。
extension ShellViewController {

    static func installReaderGreenTheme(on controller: WKUserContentController) {
        controller.addUserScript(
            WKUserScript(
                source: readerGreenThemeScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )
    }

    static var readerGreenThemeScript: String {
        #"""
        (function () {
          if (window.__bnsGreenInit) { return; }
          window.__bnsGreenInit = true;

          var FLAG = 'bns_nr_eye_green';
          var CSS_ID = 'bns-green-style';
          var CSS_TEXT = [
            '.novel-reader-overlay.bns-eye-green{--nr-bg:#c7edcc !important;--nr-fg:#20301e !important;--nr-muted:#5f7559 !important;--nr-counter-op:.64 !important;--nr-close-fg:#55704f !important;--nr-pill-bg:#b7dcbb !important;--nr-pill-fg:#1f2e1d !important;--nr-quick-bg:#b9ddbd !important;--nr-dark-pill:#1f2e1d !important;--nr-sheet-bg:#d9f0dc !important;--nr-card-bg:#cfedd2 !important;--nr-seg-active-bg:#a6d3ac !important;--nr-seg-active-fg:#1f2e1d !important;}',
            '.novel-reader-overlay.bns-eye-green .nr-theme-card.active{border-color:#20301e !important;}',
            '#nrThemeGrid .nr-theme-card[data-bns-eye]{box-shadow:inset 0 1px rgba(255,255,255,.55),0 3px 10px rgba(0,0,0,.10),0 1px 2px rgba(0,0,0,.06);}'
          ].join('\n');

          var gridObserver = null;
          var observedGrid = null;
          var barWasDark = null;

          function injectStyle() {
            if (document.getElementById(CSS_ID)) { return; }
            var s = document.createElement('style');
            s.id = CSS_ID;
            s.textContent = CSS_TEXT;
            (document.head || document.documentElement).appendChild(s);
          }

          function flagOn() {
            try { return localStorage.getItem(FLAG) === '1'; } catch (e) { return false; }
          }
          function setFlag(on) {
            try {
              if (on) { localStorage.setItem(FLAG, '1'); } else { localStorage.removeItem(FLAG); }
            } catch (e) {}
          }

          function readerEl() { return document.getElementById('novelReaderOverlay'); }
          function gridEl() { return document.getElementById('nrThemeGrid'); }

          function currentBarDark() {
            var root = document.documentElement;
            var attr = root.getAttribute('data-ios-bar-dark');
            if (attr === '1') { return true; }
            return attr === null && root.getAttribute('data-theme') === 'dark';
          }

          function postBar(dark) {
            try {
              window.webkit.messageHandlers.jmsBridge.postMessage({ type: 'bar', dark: !!dark });
            } catch (e) {}
          }

          function syncActive() {
            var grid = gridEl();
            if (!grid) { return; }
            var reader = readerEl();
            var on = flagOn() && !!reader && reader.classList.contains('bns-eye-green');
            var theme = reader ? reader.getAttribute('data-theme') : null;
            var cards = grid.querySelectorAll('.nr-theme-card');
            for (var i = 0; i < cards.length; i++) {
              var card = cards[i];
              if (card.hasAttribute('data-bns-eye')) {
                card.classList.toggle('active', on);
              } else {
                var key = card.getAttribute('data-theme-key');
                card.classList.toggle('active', !on && theme !== null && key === theme);
              }
            }
          }

          function ensureCard() {
            var grid = gridEl();
            if (!grid) { return false; }
            var card = grid.querySelector('[data-bns-eye]');
            if (card) { return false; }
            card = document.createElement('div');
            card.className = 'nr-theme-card';
            card.setAttribute('data-bns-eye', '1');
            card.style.background = '#c7edcc';
            card.style.color = '#20301e';
            card.innerHTML = '<div class="nr-theme-aa"><span>大</span><span class="sm">小</span></div><div class="nr-theme-name">护眼绿</div>';
            grid.insertBefore(card, grid.firstChild);
            return true;
          }

          function watchGrid() {
            var grid = gridEl();
            if (grid === observedGrid) { return; }
            if (gridObserver) { gridObserver.disconnect(); gridObserver = null; }
            observedGrid = grid;
            if (!grid) { return; }
            gridObserver = new MutationObserver(function () {
              if (ensureCard()) { syncActive(); }
            });
            gridObserver.observe(grid, { childList: true });
            if (ensureCard()) { syncActive(); }
          }

          function applyGreen(on) {
            var reader = readerEl();
            if (!reader) { return; }
            var wasOn = reader.classList.contains('bns-eye-green');
            reader.classList.toggle('bns-eye-green', on);
            if (on) {
              if (barWasDark === null) { barWasDark = currentBarDark(); }
              postBar(false);
            } else if (wasOn || barWasDark !== null) {
              if (barWasDark !== null) { postBar(barWasDark); }
              barWasDark = null;
            }
            syncActive();
          }

          document.addEventListener('click', function (e) {
            var t = e.target;
            if (!t || !t.closest) { return; }
            if (t.closest('[data-bns-eye]')) {
              e.preventDefault();
              e.stopPropagation();
              setFlag(true);
              applyGreen(true);
              setTimeout(function () {
                var backdrop = document.getElementById('nrSubBackdrop');
                if (backdrop) { backdrop.click(); }
              }, 170);
              return;
            }
            if (t.closest('#nrThemeGrid [data-theme-key], #nrQuickNight, #nrAutoNightBtn')) {
              if (flagOn()) { setFlag(false); }
              applyGreen(false);
            }
          }, true);

          function tick() {
            injectStyle();
            watchGrid();
            var reader = readerEl();
            if (!reader) { return; }
            var open = reader.classList.contains('open');
            var has = reader.classList.contains('bns-eye-green');
            if (flagOn() && open && !has) {
              barWasDark = null;
              applyGreen(true);
            } else if ((!flagOn() || !open) && (has || barWasDark !== null)) {
              applyGreen(false);
            }
          }

          tick();
          setInterval(tick, 500);
        })();

        """#
    }
}
