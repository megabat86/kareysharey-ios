import SwiftUI
import WebKit

/// Shares the medication editor with the owner service. Credentials stay in
/// OwnerTransport, outside the page and its navigation history.
@MainActor
struct PrescriptionTracker: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var document: String?
    @State private var issue: String?
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            Group {
                if let document, let token = session.token, !session.locked {
                    TrackerPage(document: document, token: token, session: session, store: store)
                } else if let issue {
                    ContentUnavailableView {
                        Label("Medications unavailable", systemImage: "pills")
                    } description: {
                        Text(issue)
                    } actions: {
                        Button("Retry") { retry += 1 }
                    }
                } else {
                    ProgressView("Loading medications…")
                }
            }
            .navigationTitle(session.petName ?? "Medications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: retry) {
                issue = nil
                guard let token = session.token, !session.locked else { return }
                do {
                    let html = try await TrackerRequest.load("editor", token: token)
                    guard session.token == token, !session.locked, !Task.isCancelled else { return }
                    document = html
                } catch { issue = error.localizedDescription }
            }
            .onChange(of: session.token) { _, _ in dismiss() }
        }
    }
}

private enum TrackerRequest {
    static func load(_ operation: String, token: String, body: String = "{}", id: String = "") async throws -> String {
        let route: (String, String)
        switch operation {
        case "editor": route = ("GET", "meds/editor")
        case "tracker": route = ("GET", "meds/tracker")
        case "save": route = ("POST", "meds/tracker")
        case "sms": route = ("GET", "sms")
        case "saveSms": route = ("PUT", "sms")
        case "smsTest": route = ("POST", "sms/test")
        case "verify": route = ("POST", "sms/verify")
        case "check": route = ("POST", "sms/verify/check")
        case "push": route = ("GET", "push")
        case "savePush": route = ("PUT", "push")
        case "pushTest": route = ("POST", "push/test")
        case "dose":
            guard !id.isEmpty, id != ".", id != "..",
                  let key = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
                throw KareyAPIError.invalidResponse
            }
            route = ("POST", "meds/\(key)/dose")
        default: throw KareyAPIError.invalidResponse
        }
        guard let url = URL(string: "https://kareysharey.com/api/owner/" + route.1) else {
            throw KareyAPIError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = route.0
        request.setValue(token, forHTTPHeaderField: "X-Owner-Token")
        request.setValue("ios", forHTTPHeaderField: "X-KS-Client")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if route.0 != "GET" {
            request.httpBody = Data(body.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await OwnerTransport().send(request)
        guard status != 401 else { throw KareyAPIError.unauthorized }
        guard let value = String(data: data, encoding: .utf8) else { throw KareyAPIError.invalidResponse }
        if operation == "editor" {
            guard status == 200, value.hasPrefix("<!doctype html>"), value.contains("messageHandlers.tracker")
            else { throw KareyAPIError.temporarilyUnavailable }
        } else {
            guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (200..<300).contains(status) || result["error"] is String else { throw KareyAPIError.invalidResponse }
            if operation == "tracker" {
                guard let pet = result["pet"] as? [String: Any], let petID = pet["id"] as? String,
                      !petID.isEmpty, token.hasPrefix(petID + ".") else { throw KareyAPIError.invalidResponse }
            }
        }
        return value
    }
}

@MainActor
private struct TrackerPage: UIViewRepresentable {
    let document: String
    let token: String
    let session: Session
    let store: DoseStore

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "tracker")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.loadHTMLString(document, baseURL: nil)
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.closed = true
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "tracker", contentWorld: .page)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
        private let parent: TrackerPage
        var closed = false
        init(_ parent: TrackerPage) { self.parent = parent }
        private var active: Bool { !closed && parent.session.token == parent.token && !parent.session.locked }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            guard active, frame.isMainFrame, let host = webView.window?.rootViewController else {
                completionHandler(false)
                return
            }
            var presenter = host
            while let top = presenter.presentedViewController { presenter = top }
            let alert = UIAlertController(title: "Medications", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "Continue", style: .default) { _ in completionHandler(true) })
            presenter.present(alert, animated: true)
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            guard active, message.frameInfo.isMainFrame,
                  let payload = message.body as? [String: String],
                  let op = payload["op"], op != "editor" else { replyHandler(nil, "Refresh this pet."); return }
            if op == "print", let web = message.webView {
                let controller = UIPrintInteractionController.shared
                controller.printFormatter = web.viewPrintFormatter()
                controller.present(animated: true)
                replyHandler("{}", nil)
                return
            }
            Task { @MainActor in
                guard active else { replyHandler(nil, "Refresh this pet."); return }
                if ["save", "dose"].contains(op), !parent.store.pending.isEmpty {
                    replyHandler(nil, "Sync pending doses before editing medications.")
                    return
                }
                do {
                    let result = try await TrackerRequest.load(op, token: parent.token,
                        body: payload["body"] ?? "{}", id: payload["id"] ?? "")
                    if ["save", "dose"].contains(op), parent.session.token == parent.token {
                        await parent.store.refresh()
                    }
                    guard active else { replyHandler(nil, "Refresh this pet."); return }
                    replyHandler(result, nil)
                } catch { replyHandler(nil, error.localizedDescription) }
            }
        }
    }
}
