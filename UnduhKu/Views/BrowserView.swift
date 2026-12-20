import SwiftUI
import WebKit

struct BrowserView: View {
    @EnvironmentObject var engine: DownloadEngine
    @State private var address = "https://www.google.com"
    @State private var pendingDownload: URL?
    @StateObject private var model = BrowserModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button { model.webView?.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!model.canGoBack)
                    Button { model.webView?.goForward() } label: { Image(systemName: "chevron.right") }
                        .disabled(!model.canGoForward)
                    TextField("Alamat web", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { loadAddress() }
                    Button { model.webView?.reload() } label: { Image(systemName: "arrow.clockwise") }
                }
                .padding(8)
                if model.isLoading {
                    ProgressView(value: model.progress)
                }
                WebViewContainer(model: model) { url in
                    pendingDownload = url
                }
            }
            .navigationTitle("Browser")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if model.webView?.url == nil { loadAddress() }
            }
            .onChange(of: model.currentURL) { newValue in
                if let newValue { address = newValue.absoluteString }
            }
            .alert("Unduh file ini?", isPresented: Binding(
                get: { pendingDownload != nil },
                set: { if !$0 { pendingDownload = nil } }
            )) {
                Button("Unduh") {
                    if let url = pendingDownload { engine.add(urlString: url.absoluteString) }
                    pendingDownload = nil
                }
                Button("Batal", role: .cancel) { pendingDownload = nil }
            } message: {
                Text(pendingDownload?.lastPathComponent ?? "")
            }
        }
    }

    private func loadAddress() {
        var text = address.trimmingCharacters(in: .whitespaces)
        if !text.contains("://") {
            if text.contains(".") && !text.contains(" ") {
                text = "https://" + text
            } else {
                let q = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
                text = "https://www.google.com/search?q=\(q)"
            }
        }
        if let url = URL(string: text) {
            model.webView?.load(URLRequest(url: url))
        }
    }
}

final class BrowserModel: ObservableObject {
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var currentURL: URL?
    weak var webView: WKWebView?
}

struct WebViewContainer: UIViewRepresentable {
    @ObservedObject var model: BrowserModel
    var onDownload: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(model: model, onDownload: onDownload) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        model.webView = webView
        context.coordinator.observe(webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onDownload = onDownload
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let model: BrowserModel
        var onDownload: (URL) -> Void
        private var observations: [NSKeyValueObservation] = []

        init(model: BrowserModel, onDownload: @escaping (URL) -> Void) {
            self.model = model
            self.onDownload = onDownload
        }

        func observe(_ webView: WKWebView) {
            observations = [
                webView.observe(\.canGoBack) { [weak self] wv, _ in
                    DispatchQueue.main.async { self?.model.canGoBack = wv.canGoBack }
                },
                webView.observe(\.canGoForward) { [weak self] wv, _ in
                    DispatchQueue.main.async { self?.model.canGoForward = wv.canGoForward }
                },
                webView.observe(\.isLoading) { [weak self] wv, _ in
                    DispatchQueue.main.async { self?.model.isLoading = wv.isLoading }
                },
                webView.observe(\.estimatedProgress) { [weak self] wv, _ in
                    DispatchQueue.main.async { self?.model.progress = wv.estimatedProgress }
                },
                webView.observe(\.url) { [weak self] wv, _ in
                    DispatchQueue.main.async { self?.model.currentURL = wv.url }
                }
            ]
        }

        // Tautan file yang jelas bisa diunduh → tawarkan unduh.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url,
               ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
               DownloadLogic.isDownloadableURL(url),
               navigationAction.navigationType == .linkActivated {
                decisionHandler(.cancel)
                DispatchQueue.main.async { self.onDownload(url) }
                return
            }
            decisionHandler(.allow)
        }

        // Respons attachment / MIME non-HTML → tawarkan unduh.
        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let http = navigationResponse.response as? HTTPURLResponse,
               let url = http.url {
                let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
                if disposition.contains("attachment") || DownloadLogic.isDownloadableMIME(http.mimeType) {
                    decisionHandler(.cancel)
                    DispatchQueue.main.async { self.onDownload(url) }
                    return
                }
            }
            decisionHandler(.allow)
        }

        // Tekan lama tautan → menu "Unduh tautan".
        func webView(_ webView: WKWebView,
                     contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                     completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
            guard let link = elementInfo.linkURL else {
                completionHandler(nil); return
            }
            let config = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                let download = UIAction(title: "Unduh tautan",
                                        image: UIImage(systemName: "arrow.down.circle")) { [weak self] _ in
                    self?.onDownload(link)
                }
                let open = UIAction(title: "Buka tautan",
                                    image: UIImage(systemName: "safari")) { _ in
                    webView.load(URLRequest(url: link))
                }
                return UIMenu(children: [download, open])
            }
            completionHandler(config)
        }
    }
}
