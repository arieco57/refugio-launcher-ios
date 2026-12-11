// Refugio for iOS: the same web launcher as on Android (web/, built into the app's "web" folder) in a WKWebView,
// with this file as its phone side (window.Refugio).
import UIKit
import WebKit

// No UIScene: the games draw with SDL, whose windows are made the app-delegate way.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Games.removeLeftovers()
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = LauncherController()
        window?.makeKeyAndVisible()
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        (window?.rootViewController as? LauncherController)?.reload()
    }
}

// The page's files, out of the app bundle: refugio://app/<path>
final class Pages: NSObject, WKURLSchemeHandler {
    private static let types = ["html": "text/html", "js": "text/javascript", "css": "text/css", "webp": "image/webp",
                                "png": "image/png", "svg": "image/svg+xml"]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = Bundle.main.bundleURL.appendingPathComponent("web" + path)
        let data = path.contains("..") ? nil : try? Data(contentsOf: file)
        let headers = ["Content-Type": Pages.types[file.pathExtension] ?? "application/octet-stream",
                       "Access-Control-Allow-Origin": "*"]
        let response = HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        task.didReceive(data ?? Data())
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

final class LauncherController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    let catalog = Catalog()
    private let account = Account()
    private var web: WKWebView!
    private var loaded = false
    private let runner = GameRunner()
    private var playing = false
    private var reported = false
    private var pad: LauncherPad?
    private var tv: LauncherTV?

    func reload() {
        guard !playing else { return }
        catalog.refresh(force: false)
        SteamStore.shared.resume()
        push()
    }

    // "<project>" or "<project>:<mode>"
    private func play(_ argument: String) {
        let parts = argument.split(separator: ":").map(String.init)
        guard !playing, let id = parts.first else { return }
        let modes = Games.modes(id)
        guard let mode = modes.first(where: { parts.count > 1 && $0.id == parts[1] }) ?? modes.first else { return }
        // Stick Fight does not ask for its files itself (Black Ops does): they come from Steam
        if (id == "stickfight" || id == "theforest") && !Games.installed(id) { return }
        if id == "theforest" { Games.refreshForest() }
        playing = true
        tv?.stop()
        if id == "stickfight" { Games.refreshStickFight() }
        if id == "stickfight" || id == "theforest" { SteamStore.shared.gameStarted(id) }
        if let problem = runner.start(mode) {
            playing = false
            alert("No se pudo abrir", problem)
        }
    }

    private func alert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    // the page asks for the state synchronously; here messages only go one way, so the state is pushed into the page
    private static let bridge = """
    window.__refugioState = '';
    const send = (name, arg, extra) => window.webkit.messageHandlers.refugio.postMessage({ name, arg: arg ?? '', extra: extra ?? '' });
    window.Refugio = { state: () => window.__refugioState };
    for (const name of ['refresh', 'open', 'install', 'play', 'uninstall', 'steamLogin', 'steamCode', 'steamCancel', 'steamQr', 'steamLogout', 'account', 'swapAB'])
      window.Refugio[name] = (arg, extra) => send(name, arg, extra);
    """

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 12 / 255, green: 19 / 255, blue: 15 / 255, alpha: 1)

        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(Pages(), forURLScheme: "refugio")
        configuration.userContentController.addUserScript(WKUserScript(source: Self.bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.add(self, name: "refugio")
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        web = WKWebView(frame: view.bounds, configuration: configuration)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        view.addSubview(web)
        pad = LauncherPad(onTV: { [weak self] in self?.tv?.on == true }) { [weak self] action in self?.act(action) }
        catalog.onChange = { [weak self] in self?.push() }
        account.onChange = { [weak self] in self?.push() }
        SteamStore.shared.onChange = { [weak self] in self?.push() }
        SteamStore.shared.resume()
        web.load(URLRequest(url: URL(string: "refugio://app/index.html")!))
        catalog.refresh(force: false)
    }

    // a gamepad's or the remote's action, for the page
    private func act(_ action: String) {
        guard !playing else { return }
        web.evaluateJavaScript("window.refugioPad && window.refugioPad('\(action)')")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if tv == nil && !playing { tv = LauncherTV(web: web, home: self) { [weak self] action in self?.act(action) } }
        guard !reported else { return }
        reported = true
        Diag.offerReport(from: self)
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        push()
    }

    // the page never navigates away
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == "refugio" ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loaded = false
        webView.reload()
    }

    private func push() {
        guard loaded, !playing else { return }
        var all = catalog.state()
        all["account"] = account.state()
        all["swapAB"] = Settings.swapAB
        guard let state = try? JSONSerialization.data(withJSONObject: all),
              let text = String(data: state, encoding: .utf8),
              let quoted = try? JSONSerialization.data(withJSONObject: [text]),
              let list = String(data: quoted, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.__refugioState = \(list)[0]")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let name = body["name"] as? String else { return }
        let argument = body["arg"] as? String ?? ""
        switch name {
        case "refresh":
            catalog.refresh(force: true)
        case "open":
            if let url = URL(string: argument), url.scheme == "https" { UIApplication.shared.open(url) }
        // installing Black Ops is the game's own first screen: it asks for the files of the player's copy
        case "install" where argument == "stickfight" || argument == "theforest":
            SteamStore.shared.install(argument)
        case "play", "install":
            play(argument)
        case "uninstall":
            if argument == "stickfight" || argument == "theforest" { SteamStore.shared.removeDownload(argument) }
            Games.uninstall(argument)
            push()
        case "steamLogin":
            SteamStore.shared.signIn(user: argument, password: body["extra"] as? String ?? "")
        case "steamQr":
            SteamStore.shared.signInWithQR()
        case "steamCode":
            SteamStore.shared.submit(code: argument)
        case "steamCancel":
            SteamStore.shared.cancel()
        case "steamLogout":
            SteamStore.shared.logout()
        case "account":
            account.run(argument)
        case "swapAB":
            Settings.swapAB = argument == "1"
            push()
        default:
            break
        }
    }
}
