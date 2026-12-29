import Foundation
import OSLog
import WebKit

/// Runs Privatemode's own JavaScript/WebAssembly SDK in an invisible web view.
///
/// The SDK checks the attestation of Privatemode's servers and encrypts requests on this device, so no proxy is
/// needed. If verification fails nothing is sent; there is deliberately no fallback to an unverified connection.
@MainActor
final class PrivatemodeEngine: NSObject {
    static let shared = PrivatemodeEngine(sdk: Bundle.main.bundleURL.appending(path: "privatemode"))

    private static let log = Logger(subsystem: "app.boxapp.ios", category: "privatemode")

    private static let startFailure = AppError("The Privatemode component could not start")

    private let files: SDKFiles
    private var page: WKWebView?
    private var loading: Task<WKWebView, any Error>?
    private var loaded: CheckedContinuation<Void, any Error>?
    private let timeout: Duration

    init(sdk: URL, timeout: Duration = .seconds(150)) {
        files = SDKFiles(directory: sdk)
        self.timeout = timeout
    }

    /// Verifies the deployment and the key without sending any content.
    func verify(apiKey: String) async throws { _ = try await run(apiKey: apiKey, body: nil) }

    /// Sends an encrypted chat completion request, verifying the deployment first if that has not happened yet.
    func chatCompletion(apiKey: String, body: Data) async throws -> Data {
        Data(try await run(apiKey: apiKey, body: String(decoding: body, as: UTF8.self)).utf8)
    }

    private struct Reply: Decodable {
        var result: String?
        var error: String?
        var status: Int?
        var network: Bool?
        var verifying: Bool?
    }

    private func run(apiKey: String, body: String?) async throws -> String {
        let page = try await readyPage()
        let json: String
        do {
            json = try await call(page, ["key": apiKey, "body": body ?? NSNull()])
        } catch {
            // The page hung or iOS ended its process. Start afresh and let the caller try again later.
            if self.page === page { discard() }
            throw error
        }
        let reply = try JSONDecoder().decode(Reply.self, from: Data(json.utf8))
        if let result = reply.result { return result }
        let message = reply.error ?? "Unknown error"
        if let status = reply.status { throw HTTPError(status: status, message: message) }
        if reply.network == true { throw URLError(.cannotConnectToHost) }
        if reply.verifying == true { throw AppError("Privatemode could not be verified, so nothing was sent. \(message)".clipped(400)) }
        throw AppError(message.clipped(400))
    }

    private func call(_ page: WKWebView, _ arguments: [String: Any]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            var waiting: CheckedContinuation<String, any Error>? = continuation
            func finish(_ result: Result<String, any Error>) {
                waiting?.resume(with: result)
                waiting = nil
            }
            let timer = Task {
                try await Task.sleep(for: timeout)
                finish(.failure(URLError(.timedOut)))
            }
            page.callAsyncJavaScript("await window.ready; return await window.privatemode(key, body)", arguments: arguments, in: nil, in: .page) { result in
                timer.cancel()
                if case .failure(let error) = result { Self.log.error("Page call failed: \((error as NSError).userInfo, privacy: .public)") }
                switch result {
                case .success(let value as String): finish(.success(value))
                case .failure(let error as WKError) where error.code == .javaScriptExceptionOccurred: finish(.failure(Self.startFailure))
                default: finish(.failure(URLError(.networkConnectionLost)))
                }
            }
        }
    }

    // MARK: Page

    private func readyPage() async throws -> WKWebView {
        if let loading { return try await loading.value } // `page` is already set, but not usable yet
        if let page { return page }
        let task = Task { try await load() }
        loading = task
        defer { loading = nil }
        return try await task.value
    }

    private func load() async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(files, forURLScheme: SDKFiles.scheme)
        config.preferences.inactiveSchedulingPolicy = .none // it is never on screen, but must keep working
        let page = WKWebView(frame: .zero, configuration: config)
        page.navigationDelegate = self
        self.page = page
        do {
            try await withCheckedThrowingContinuation { continuation in
                loaded = continuation
                page.load(URLRequest(url: URL(string: "\(SDKFiles.scheme)://sdk/index.html")!))
            }
        } catch {
            discard()
            throw Self.startFailure
        }
        return page
    }

    private func discard() {
        page?.navigationDelegate = nil
        page = nil
    }

    private func finishLoading(_ result: Result<Void, any Error>) {
        loaded?.resume(with: result)
        loaded = nil
    }
}

extension PrivatemodeEngine: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finishLoading(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finishLoading(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finishLoading(.failure(error))
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoading(.failure(URLError(.networkConnectionLost)))
        if page === webView { discard() }
    }
}

/// Serves the bundled SDK to the page, and nothing else.
private final class SDKFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "boxapp-sdk"
    private let directory: URL
    private static let types = ["html": "text/html", "js": "text/javascript", "wasm": "application/wasm"]

    init(directory: URL) { self.directory = directory }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let type = Self.types[url.pathExtension] else {
            return task.didFailWithError(URLError(.unsupportedURL))
        }
        let name = url.lastPathComponent
        let data = name == "index.html" ? Data(Self.page.utf8) : try? Data(contentsOf: directory.appending(path: name), options: .mappedIfSafe)
        guard let data, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": type, "Content-Length": "\(data.count)",
        ]) else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    /// `window.privatemode(key, body)` verifies once per key, then sends `body` if there is one. Always answers with JSON.
    private static let page = """
    <!DOCTYPE html>
    <meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy"
          content="default-src 'none'; script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'; connect-src 'self' https:">
    <script>
    // The load event may fire before the module below has run.
    window.ready = new Promise((resolve, reject) => {
      window.started = resolve;
      addEventListener('error', () => reject(new Error('SDK failed to load')), true);
    });
    </script>
    <script type="module">
    import { PrivatemodeCore } from './privatemode-ai.js';

    let session = null;

    function connect(key) {
      if (session?.key === key) return session.ready;
      const core = new PrivatemodeCore({
        apiKey: key, dangerouslyAllowBrowser: true, browserWasmURL: './privatemode.wasm', enableWasmLogging: false,
      });
      const current = { key };
      current.ready = (async () => {
        await core.verify();
        await core.refreshSecret();
        return core;
      })().catch(error => {
        if (session === current) session = null; // verify again next time
        throw error;
      });
      session = current;
      return current.ready;
    }

    window.privatemode = async (key, body) => {
      let verifying = true;
      try {
        const core = await connect(key);
        verifying = false;
        if (body === null) return JSON.stringify({ result: '' });
        const response = await core.chatCompletions(JSON.parse(body));
        return JSON.stringify({ result: JSON.stringify(response.body) });
      } catch (error) {
        const message = String(error?.message ?? error);
        const status = error?.status ?? Number(message.match(/status code: (\\d{3})/)?.[1]);
        return JSON.stringify({
          error: message, verifying, status: status || undefined,
          network: /fetch\\(\\) failed|Load failed|Failed to fetch|NetworkError/.test(message),
        });
      }
    };
    window.started();
    </script>
    """
}
