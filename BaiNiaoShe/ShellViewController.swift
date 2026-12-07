import UIKit
import WebKit
import MediaPlayer

final class ShellViewController: UIViewController {

    private enum Site {
        static let homeURL = URL(string: "https://bainiaoshe.com/")!
        static let host = "bainiaoshe.com"
        static let bridgeName = "jmsBridge"
    }

    private lazy var webView: WKWebView = makeWebView()
    private let refreshControl = UIRefreshControl()
    private lazy var errorView: UIView = makeErrorView()

    private weak var errorDetailLabel: UILabel?
    private var lastRequestedURL: URL = Site.homeURL

    private var isDarkTheme = false {
        didSet {
            guard isDarkTheme != oldValue else { return }
            applyTheme()
        }
    }

    /// 播放器是否打开（决定是否允许横屏、是否隐藏系统状态栏、是否启用手势）。
    private var isPlayerOpen = false {
        didSet {
            guard isPlayerOpen != oldValue else { return }
            updateStatusBarAndHomeIndicator()
            refreshSupportedOrientations()
            playerPanGesture?.isEnabled = isPlayerOpen
            webView.scrollView.isScrollEnabled = !isPlayerOpen
            if isPlayerOpen {
                view.bringSubviewToFront(gestureHUD)
            } else {
                hideGestureHUD(immediately: true)
                requestOrientation(.portrait)
            }
        }
    }

    /// 播放器是否处于“横屏全屏”状态（站点会给 overlay 加 is-landscape）。
    private var isPlayerFullscreen = false {
        didSet {
            guard isPlayerFullscreen != oldValue else { return }
            updateStatusBarAndHomeIndicator()
            if isPlayerFullscreen {
                requestOrientation(.landscapeLeft)
            }
        }
    }

    // MARK: - Player gesture state

    private enum PanMode {
        case none
        case brightness
        case volume
    }

    private weak var playerPanGesture: UIPanGestureRecognizer?
    private var panStartPoint: CGPoint?
    private var panStartValue: CGFloat = 0
    private var panMode: PanMode = .none

    private let volumeView = MPVolumeView(frame: CGRect(x: -300, y: -300, width: 40, height: 40))
    private var volumeSlider: UISlider? {
        volumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    private let gestureHUD = UIView()
    private let gestureHUDIcon = UIImageView()
    private let gestureHUDTrack = UIView()
    private let gestureHUDFill = UIView()
    private var gestureHUDFillWidth: NSLayoutConstraint?
    private var gestureHUDHideWorkItem: DispatchWorkItem?

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        installWebView()
        installRefreshControl()
        installErrorView()
        installPlayerGestures()
        loadHome()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        isDarkTheme ? .lightContent : .darkContent
    }

    override var prefersStatusBarHidden: Bool {
        isPlayerOpen
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        isPlayerOpen
    }

    /// 平时锁竖屏；播放器打开后允许横屏，交给站点自己的横屏布局。
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        isPlayerOpen ? .allButUpsideDown : .portrait
    }

    override var shouldAutorotate: Bool {
        isPlayerOpen
    }

    // MARK: - Setup

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let controller = WKUserContentController()
        controller.addUserScript(
            WKUserScript(
                source: Self.bootstrapScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        controller.addUserScript(
            WKUserScript(
                source: Self.fullscreenStyleScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )
        controller.add(self, name: Site.bridgeName)
        configuration.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.customUserAgent = Self.safariUserAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.alwaysBounceVertical = true
        webView.scrollView.backgroundColor = .clear
        // 禁止原生双指缩放：站点自己实现了阅读器缩放，两层叠在一起会把页面放大裁边。
        webView.scrollView.minimumZoomScale = 1
        webView.scrollView.maximumZoomScale = 1
        webView.scrollView.bouncesZoom = false
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        return webView
    }

    private func installWebView() {
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func installRefreshControl() {
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refreshControl
    }

    private func installErrorView() {
        view.addSubview(errorView)
        NSLayoutConstraint.activate([
            errorView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            errorView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            errorView.topAnchor.constraint(equalTo: view.topAnchor),
            errorView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func makeErrorView() -> UIView {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = .systemBackground
        container.isHidden = true

        let iconView = UIImageView(image: UIImage(systemName: "wifi.exclamationmark"))
        iconView.tintColor = .tertiaryLabel
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = UILabel()
        titleLabel.text = "页面加载失败"
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textAlignment = .center

        let detailLabel = UILabel()
        detailLabel.text = "请检查网络连接后重试"
        detailLabel.font = .systemFont(ofSize: 15)
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        errorDetailLabel = detailLabel

        var buttonConfiguration = UIButton.Configuration.filled()
        buttonConfiguration.title = "重新加载"
        buttonConfiguration.cornerStyle = .capsule
        buttonConfiguration.baseBackgroundColor = UIColor(red: 0.36, green: 0.35, blue: 0.87, alpha: 1.0)
        let retryButton = UIButton(configuration: buttonConfiguration)
        retryButton.addTarget(self, action: #selector(retryLoading), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, detailLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.setCustomSpacing(22, after: detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -24),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -32),
            iconView.widthAnchor.constraint(equalToConstant: 46),
            iconView.heightAnchor.constraint(equalToConstant: 46),
            retryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 170),
            retryButton.heightAnchor.constraint(equalToConstant: 46)
        ])
        return container
    }

    // MARK: - Player gestures (brightness / volume)

    private func installPlayerGestures() {
        volumeView.alpha = 0.01
        volumeView.isUserInteractionEnabled = false
        view.addSubview(volumeView)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePlayerPan(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = self
        pan.isEnabled = false
        view.addGestureRecognizer(pan)
        playerPanGesture = pan

        gestureHUD.translatesAutoresizingMaskIntoConstraints = false
        gestureHUD.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        gestureHUD.layer.cornerRadius = 18
        gestureHUD.alpha = 0
        gestureHUD.isUserInteractionEnabled = false
        view.addSubview(gestureHUD)

        gestureHUDIcon.translatesAutoresizingMaskIntoConstraints = false
        gestureHUDIcon.tintColor = .white
        gestureHUDIcon.contentMode = .scaleAspectFit

        gestureHUDTrack.translatesAutoresizingMaskIntoConstraints = false
        gestureHUDTrack.backgroundColor = UIColor.white.withAlphaComponent(0.28)
        gestureHUDTrack.layer.cornerRadius = 2

        gestureHUDFill.translatesAutoresizingMaskIntoConstraints = false
        gestureHUDFill.backgroundColor = .white
        gestureHUDFill.layer.cornerRadius = 2
        gestureHUDTrack.addSubview(gestureHUDFill)

        gestureHUD.addSubview(gestureHUDIcon)
        gestureHUD.addSubview(gestureHUDTrack)

        NSLayoutConstraint.activate([
            gestureHUD.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            gestureHUD.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            gestureHUD.widthAnchor.constraint(equalToConstant: 148),
            gestureHUD.heightAnchor.constraint(equalToConstant: 84),
            gestureHUDIcon.centerXAnchor.constraint(equalTo: gestureHUD.centerXAnchor),
            gestureHUDIcon.topAnchor.constraint(equalTo: gestureHUD.topAnchor, constant: 16),
            gestureHUDIcon.widthAnchor.constraint(equalToConstant: 26),
            gestureHUDIcon.heightAnchor.constraint(equalToConstant: 26),
            gestureHUDTrack.leadingAnchor.constraint(equalTo: gestureHUD.leadingAnchor, constant: 19),
            gestureHUDTrack.trailingAnchor.constraint(equalTo: gestureHUD.trailingAnchor, constant: -19),
            gestureHUDTrack.topAnchor.constraint(equalTo: gestureHUDIcon.bottomAnchor, constant: 12),
            gestureHUDTrack.heightAnchor.constraint(equalToConstant: 4),
            gestureHUDFill.leadingAnchor.constraint(equalTo: gestureHUDTrack.leadingAnchor),
            gestureHUDFill.topAnchor.constraint(equalTo: gestureHUDTrack.topAnchor),
            gestureHUDFill.bottomAnchor.constraint(equalTo: gestureHUDTrack.bottomAnchor)
        ])

        let fillWidth = gestureHUDFill.widthAnchor.constraint(equalToConstant: 0)
        fillWidth.isActive = true
        gestureHUDFillWidth = fillWidth
    }

    @objc private func handlePlayerPan(_ gesture: UIPanGestureRecognizer) {
        guard isPlayerOpen else { return }
        let location = gesture.location(in: view)

        switch gesture.state {
        case .began:
            panStartPoint = location
            panMode = .none
        case .changed:
            guard let start = panStartPoint else { return }
            let dx = location.x - start.x
            let dy = location.y - start.y

            if panMode == .none {
                guard abs(dy) > 8 || abs(dx) > 8 else { return }
                guard abs(dy) > abs(dx) * 1.2 else {
                    gesture.state = .cancelled
                    return
                }
                let isLeftSide = start.x < view.bounds.width / 2
                panMode = isLeftSide ? .brightness : .volume
                if panMode == .brightness {
                    panStartValue = UIScreen.main.brightness
                    gestureHUDIcon.image = UIImage(systemName: "sun.max.fill")
                } else {
                    panStartValue = CGFloat(volumeSlider?.value ?? 0)
                    gestureHUDIcon.image = UIImage(systemName: "speaker.wave.2.fill")
                }
                showGestureHUD()
            }

            let delta = -dy / max(1, view.bounds.height * 0.6)
            let value = min(1, max(0, panStartValue + delta))
            if panMode == .brightness {
                UIScreen.main.brightness = value
            } else {
                volumeSlider?.value = Float(value)
            }
            updateGestureHUD(value: value)
        case .ended, .cancelled, .failed:
            if panMode != .none {
                scheduleHideGestureHUD()
            }
            panStartPoint = nil
            panMode = .none
        default:
            break
        }
    }

    private func showGestureHUD() {
        gestureHUDHideWorkItem?.cancel()
        view.bringSubviewToFront(gestureHUD)
        UIView.animate(withDuration: 0.12) {
            self.gestureHUD.alpha = 1
        }
    }

    private func updateGestureHUD(value: CGFloat) {
        let trackWidth = max(1, gestureHUDTrack.bounds.width)
        gestureHUDFillWidth?.constant = trackWidth * value
        gestureHUD.alpha = 1
    }

    private func scheduleHideGestureHUD() {
        gestureHUDHideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.hideGestureHUD(immediately: false)
        }
        gestureHUDHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    private func hideGestureHUD(immediately: Bool) {
        gestureHUDHideWorkItem?.cancel()
        if immediately {
            gestureHUD.alpha = 0
            gestureHUDFillWidth?.constant = 0
            return
        }
        UIView.animate(withDuration: 0.2) {
            self.gestureHUD.alpha = 0
        }
    }

    // MARK: - Orientation

    private func updateStatusBarAndHomeIndicator() {
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    private func refreshSupportedOrientations() {
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    private func requestOrientation(_ mask: UIInterfaceOrientationMask) {
        if #available(iOS 16.0, *) {
            guard let scene = view.window?.windowScene else { return }
            setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        } else {
            let target: UIInterfaceOrientation = mask.contains(.landscapeLeft) ? .landscapeLeft : .portrait
            UIDevice.current.setValue(target.rawValue, forKey: "orientation")
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    // MARK: - Loading

    private func loadHome() {
        lastRequestedURL = Site.homeURL
        hideError()
        webView.load(URLRequest(url: Site.homeURL))
    }

    @objc private func handleRefresh() {
        hideError()
        if webView.url == nil {
            webView.load(URLRequest(url: lastRequestedURL))
        } else {
            webView.reload()
        }
    }

    @objc private func retryLoading() {
        hideError()
        let target = webView.url ?? lastRequestedURL
        lastRequestedURL = target
        webView.load(URLRequest(url: target))
    }

    private func showError(_ error: Error) {
        errorDetailLabel?.text = (error as NSError).localizedDescription
        errorView.isHidden = false
        view.bringSubviewToFront(errorView)
        refreshControl.endRefreshing()
    }

    private func hideError() {
        if !errorView.isHidden {
            errorView.isHidden = true
        }
    }

    private func applyTheme() {
        let background: UIColor = isDarkTheme ? .black : .white
        view.backgroundColor = background
        webView.backgroundColor = background
        webView.scrollView.backgroundColor = background
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - Helpers

    private static func isSiteURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == Site.host || host.hasSuffix("." + Site.host)
    }

    private static var safariUserAgent: String {
        let systemVersion = UIDevice.current.systemVersion
        let underscored = systemVersion.replacingOccurrences(of: ".", with: "_")
        let major = systemVersion.split(separator: ".").first.map(String.init) ?? "17"
        if UIDevice.current.userInterfaceIdiom == .pad {
            return "Mozilla/5.0 (iPad; CPU OS \(underscored) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
        }
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(underscored) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
    }

    private static let fullscreenCSS = """
    @media (orientation: portrait) {
      html.is-real-phone #animePlayerOverlay.open.is-landscape{top:0!important;left:0!important;width:100vw!important;height:100vh!important;zoom:1!important;border-top-width:0!important;border-radius:0!important;}
      #animePlayerOverlay.is-landscape .aplayer-stage-wrap{width:100vh!important;height:100vw!important;inset:50% auto auto 50%!important;transform:translate(-50%,-50%) rotate(90deg)!important;}
      #animePlayerOverlay.is-landscape .aplayer-canvas-area{width:100%!important;height:100%!important;aspect-ratio:auto!important;}
    }
    #animePlayerOverlay .aplayer-video-el{object-fit:contain!important;}
    .phone-shell:has(>#animePlayerOverlay.open)>.status-bar{opacity:0!important;}
    """

    private static var fullscreenStyleScript: String {
        """
        (function () {
          var css = `\(fullscreenCSS)`;
          function inject() {
            try {
              if (document.getElementById('bns-fullscreen-style')) { return; }
              var style = document.createElement('style');
              style.id = 'bns-fullscreen-style';
              style.textContent = css;
              (document.head || document.documentElement).appendChild(style);
            } catch (e) {}
          }
          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', inject);
          } else {
            inject();
          }
          setInterval(inject, 2000);
        })();
        """
    }

    private static let bootstrapScript = #"""
    (function () {
      try {
        Object.defineProperty(window.navigator, 'standalone', {
          get: function () { return true; },
          configurable: true
        });
      } catch (e) {}
      try {
        var nativeMatchMedia = window.matchMedia.bind(window);
        window.matchMedia = function (query) {
          if (typeof query === 'string' && query.indexOf('display-mode: standalone') !== -1) {
            return {
              matches: true,
              media: query,
              onchange: null,
              addListener: function () {},
              removeListener: function () {},
              addEventListener: function () {},
              removeEventListener: function () {},
              dispatchEvent: function () { return false; }
            };
          }
          return nativeMatchMedia(query);
        };
      } catch (e) {}

      window.__BAINIAO_IOS_SHELL__ = true;

      function post(payload) {
        try {
          window.webkit.messageHandlers.jmsBridge.postMessage(payload);
        } catch (e) {}
      }

      function isBarDark() {
        try {
          var root = document.documentElement;
          if (!root) { return false; }
          if (root.getAttribute('data-ios-bar-dark') === '1') { return true; }
          if (root.getAttribute('data-ios-bar-dark') === null && root.getAttribute('data-theme') === 'dark') {
            return true;
          }
        } catch (e) {}
        return false;
      }

      function sync() {
        post({ type: 'bar', dark: isBarDark() });
      }

      window.syncIosStatusBar = sync;

      function watch() {
        sync();
        try {
          var root = document.documentElement;
          if (root && window.MutationObserver) {
            new MutationObserver(sync).observe(root, {
              attributes: true,
              attributeFilter: ['data-theme', 'data-ios-bar-dark']
            });
          }
          document.addEventListener('visibilitychange', sync);
          window.addEventListener('pageshow', sync);
        } catch (e) {}
      }

      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', watch);
      } else {
        watch();
      }

      var lastOpen = null;
      var lastFullscreen = null;
      function syncPlayerState() {
        var open = false;
        var fullscreen = false;
        try {
          var overlay = document.getElementById('animePlayerOverlay');
          open = !!(overlay && overlay.classList.contains('open'));
          fullscreen = !!(overlay && overlay.classList.contains('is-landscape'));
        } catch (e) {}
        if (open === lastOpen && fullscreen === lastFullscreen) { return; }
        lastOpen = open;
        lastFullscreen = fullscreen;
        post({ type: 'player', open: open, fullscreen: fullscreen });
      }
      window.__syncBainiaoPlayerState = syncPlayerState;
      setInterval(syncPlayerState, 200);
    })();
    """#
}

// MARK: - UIGestureRecognizerDelegate

extension ShellViewController: UIGestureRecognizerDelegate {

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === playerPanGesture else { return true }
        guard isPlayerOpen else { return false }
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: view)
        return abs(velocity.y) > abs(velocity.x)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === playerPanGesture || otherGestureRecognizer === playerPanGesture
    }
}

// MARK: - WKScriptMessageHandler

extension ShellViewController: WKScriptMessageHandler {

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Site.bridgeName,
              let payload = message.body as? [String: Any]
        else { return }

        let type = payload["type"] as? String
        switch type {
        case "bar", "theme":
            let dark = (payload["dark"] as? Bool) ?? ((payload["dark"] as? NSNumber)?.boolValue ?? false)
            isDarkTheme = dark
        case "player":
            let fullscreen = (payload["fullscreen"] as? Bool) ?? ((payload["fullscreen"] as? NSNumber)?.boolValue ?? false)
            let open = (payload["open"] as? Bool) ?? ((payload["open"] as? NSNumber)?.boolValue ?? fullscreen)
            isPlayerOpen = open
            isPlayerFullscreen = fullscreen && open
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate

extension ShellViewController: WKNavigationDelegate {

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        switch url.scheme?.lowercased() ?? "" {
        case "http", "https":
            if Self.isSiteURL(url) {
                lastRequestedURL = url
                decisionHandler(.allow)
            } else {
                openExternally(url)
                decisionHandler(.cancel)
            }
        case "about", "data", "blob", "javascript", "file":
            decisionHandler(.allow)
        default:
            openExternally(url)
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refreshControl.endRefreshing()
        hideError()
        if let url = webView.url {
            lastRequestedURL = url
        }
        if webView.scrollView.zoomScale != 1 {
            webView.scrollView.setZoomScale(1, animated: false)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    private func handleFailure(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        showError(error)
    }

    private func openExternally(_ url: URL) {
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }
}

// MARK: - WKUIDelegate

extension ShellViewController: WKUIDelegate {

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        forNavigationAction navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        if Self.isSiteURL(url) {
            webView.load(URLRequest(url: url))
        } else {
            openExternally(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { textField in
            textField.text = defaultText
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak alert] _ in
            completionHandler(alert?.textFields?.first?.text)
        })
        present(alert, animated: true)
    }
}
