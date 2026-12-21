import SwiftUI
import UIKit
import WebKit

struct InAppCalculatorsView: View {
    var body: some View {
        Screen("Calculators") {
            List {
                ForEach(PetCalculator.allCases) { tool in
                    NavigationLink {
                        CalculatorPage(tool: tool)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: tool.icon)
                                .font(.title2)
                                .foregroundStyle(Theme.onYellow)
                                .frame(width: 44, height: 44)
                                .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 13))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(tool.name).font(.headline).foregroundStyle(Theme.ink)
                                Text(tool.title).font(.subheadline).foregroundStyle(Theme.sub)
                            }
                        }.padding(.vertical, 7)
                    }
                }
                .listRowBackground(Theme.card)
                Text("Calculator inputs are temporary. You can review a feeding plan and save meal reminders on this iPhone.")
                    .font(.footnote).foregroundStyle(Theme.sub).listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
        }
    }
}

enum PetCalculator: String, CaseIterable, Identifiable {
    case feeding = "weight.kareysharey.com"
    case toxin = "tox.kareysharey.com"

    var id: String { rawValue }
    var name: String { self == .feeding ? "I’m Hungie!" : "Dog vs. Chocolate" }
    var title: String { self == .feeding ? "Feeding planner" : "Toxin calculator" }
    var icon: String { self == .feeding ? "fork.knife" : "function" }
    var url: URL { URL(string: "https://" + rawValue + "/")! }

    /// The two public tools are single pages. A section jump stays on the same origin and path.
    func allows(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme?.lowercased() == "https" && url.host?.lowercased() == rawValue
            && url.user == nil && url.password == nil && url.port == nil
            && (url.path.isEmpty || url.path == "/") && url.query == nil
            && !(url.fragment ?? "").hasPrefix("import=")
    }

    /// Permit the page and first-party presentation assets, including the planner's ES modules.
    /// Block all other resource types (XHR/fetch, sockets, beacons) and third-party origins.
    var resourceRules: String {
        let host = rawValue.replacingOccurrences(of: ".", with: #"\\."#)
        return """
        [
          {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https://\(host)/","resource-type":["document","image","style-sheet","script","font"]},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^data:image/","resource-type":["image"]},"action":{"type":"ignore-previous-rules"}}
        ]
        """
    }

    /// Check rendered outputs as well as inputs. A successful HTML response alone could
    /// still mean the planner's script or food catalog failed to load.
    var ready: String {
        switch self {
        case .feeding:
            return "!!(document.querySelector('#weight') && document.querySelector('#targetKcal') && document.querySelector('#dayTotals .total-tile') && document.querySelector('#wholeDayTable .whole-row'))"
        case .toxin:
            return "!!(document.querySelector('#w') && document.querySelector('#list .r-qty input') && document.querySelector('#wchips button'))"
        }
    }

    /// The public site's sign-in, PIN, email and print flows do not run here. Leave
    /// calculator inputs, results, warnings and contact numbers in the original page.
    static let presentation = #"""
    (() => {
      const css = document.createElement('style');
      css.textContent = `
        #send, a[href="#send"], #sidlg, #vedlg, .mailnote, .whenact,
        [data-a="hop"], [data-a="signin"], [data-a="log"], [data-a="email"],
        [data-a="verify-email"], [data-a="emailme"], [data-a="pdf"] {display:none !important}
        a[target="_blank"] {text-decoration:none !important;color:inherit !important;pointer-events:none}
        /* Keep the test banner in flow so its actual height pushes the heading down.
           The calculator's emergency banner and its actions keep their original behavior. */
        @media screen {
          body.testmode #topbar.test.show {position:sticky; top:0; transform:none; transition:none}
          body.testmode .verdict {top:var(--bar,0px)}
          body.testmode #topbar .msg {flex:1 1 185px}
          body.testmode #topbar button {min-height:44px;white-space:normal}
        }
        /* The chocolate calculator has its own palette. Scope these colors to the feeding planner. */
        @media (prefers-color-scheme:dark) {
          html.ks-feeding {
            color-scheme:dark; --ink:#f4f8fc; --muted:#bacddf; --line:#42586c;
            --paper:#192c3d; --cream:#24394c; --peach:#543621; --orange:#ffac79;
            --orange-dark:#ffc99a; --sage:#173f38; --green:#a6e9cd; --blue:#183e56; --blue-ink:#c1e6ff;
            background:#101c29;
          }
          .ks-feeding body,.ks-feeding .hero {background:#101c29}
          .ks-feeding :is(.card,.model-card,.food-card,.send-card,.send-panel) {background:#1d3044}
          .ks-feeding :is(.lede,.audit-content,.food-metric input[readonly],.minus,.equals) {color:var(--muted)}
          .ks-feeding :is(.table-head,.goal-switch,.share-pills,.budget-strip,.food-metric,
             .total-tile,.source-grid a,.food-name input,.food-name select,.extra-row input:focus,
             .extra-row select:focus,.range-track) {background:var(--cream)}
          .ks-feeding :is(.goal-switch button.on,.share-pills button.on,.button.primary,
             .brand-mark,.step-nav a:hover) {background:#ffb07b;color:#19232f}
          .ks-feeding :is(.audit-card,.audit-card summary span,.remove) {color:#ffcb93;background:#493621}
          .ks-feeding .hero-visual {mix-blend-mode:normal}
          .ks-feeding .target-card {--ink:#fff;--muted:#e7dbd2}
        }
        input, select, textarea {font-size:max(16px,1em)}
      `;
      if (document.querySelector('#targetKcal')) document.documentElement.classList.add('ks-feeding');
      document.head.appendChild(css);
      const banner = document.querySelector('#topbar');
      if (banner && typeof ResizeObserver !== 'undefined') {
        const syncHeight = () => {
          if (banner.matches('.test.show')) {
            document.documentElement.style.setProperty('--bar', banner.offsetHeight + 'px');
          }
        };
        new ResizeObserver(syncHeight).observe(banner);
        syncHeight();
      }
      document.querySelectorAll('#send input, #send button, #sidlg input').forEach(field => field.disabled = true);
      document.querySelectorAll('.method p').forEach(line => {
        if (line.textContent.trim().startsWith('Logging and email.')) line.hidden = true;
      });
      const note = document.querySelector('#whenbox .sub');
      if (note && note.textContent.includes('48 hours')) {
        note.textContent = 'Times use this device’s time zone. Closing the calculator clears these entries.';
      }
    })();
    """#
}

@MainActor
struct CalculatorPage: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: CalculatorHost
    @State private var plannerSheet: PlannerSheet?
    @State private var transferring = false
    @State private var plannerMessage: String?

    private enum PlannerSheet: Identifiable {
        case guide(PlannerProfile?)
        case meals(FeedingMenu)

        var id: String {
            switch self {
            case .guide: return "guide"
            case .meals: return "meals"
            }
        }
    }

    init(tool: PetCalculator) {
        _model = StateObject(wrappedValue: CalculatorHost(tool: tool))
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.tool == .feeding {
                Text("Check the example foods, portions and label values. Web estimates are for adults. Use the guide for growth, pregnancy or nursing.")
                    .font(.footnote).foregroundStyle(Theme.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.top, 8)
                ViewThatFits(in: .horizontal) {
                    HStack { plannerButtons }
                    VStack { plannerButtons }
                }
                .buttonStyle(.bordered)
                .disabled(transferring || !model.ready)
                .padding(6)
                if let plannerMessage {
                    Text(plannerMessage).font(.footnote).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14).padding(.bottom, 6)
                }
            }
            ZStack {
                CalculatorSurface(webView: model.webView)
                    .accessibilityIdentifier("kareysharey.calculators.in.app")
                    .opacity(model.ready ? 1 : 0)
                    .allowsHitTesting(model.ready)
                    .accessibilityHidden(!model.ready)
                if let error = model.error {
                    ContentUnavailableView {
                        Label("Calculator unavailable", systemImage: "exclamationmark.circle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try again") { model.load() }.buttonStyle(.borderedProminent)
                    }
                } else if !model.ready {
                    ProgressView("Opening \(model.tool.name)…")
                }
            }
        }
        .background(Theme.ground)
        .navigationTitle(model.tool.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    plannerMessage = nil
                    model.load()
                } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Reload calculator")
                    .disabled(transferring || (!model.ready && model.error == nil))
                Button("Done") { dismiss() }
            }
        }
        .onAppear { model.start() }
        .sheet(item: $plannerSheet) { item in
            NavigationStack {
                switch item {
                case .guide(let profile):
                    EnergyGuideView(profile: profile) { target in
                        transfer {
                            let applied = await model.planner(PlannerImport.setTarget, arguments: ["target": target])
                            plannerMessage = (applied as? Bool) == true
                                ? "Target updated. Check custom portions before using this plan."
                                : "Couldn’t apply this target. Check the planner and try again."
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { plannerSheet = nil }
                        }
                    }
                case .meals(let menu):
                    FeedingEditor(imported: menu)
                }
            }
        }
        .alert("Phone number", isPresented: $model.showNumber) {
            Button("Copy number") { UIPasteboard.general.string = model.phoneNumber }
            Button("Close", role: .cancel) {}
        } message: {
            Text(model.phoneNumber)
        }
    }

    @ViewBuilder private var plannerButtons: some View {
        Button("Calorie guide") {
            transfer {
                let json = await model.planner(PlannerImport.readProfile) as? String
                let profile = json.flatMap { try? JSONDecoder().decode(PlannerProfile.self, from: Data($0.utf8)) }
                plannerSheet = .guide(profile)
            }
        }
        Button("Review meals") {
            transfer {
                guard let json = await model.planner(PlannerImport.readMenu) as? String,
                      let menu = PlannerImport.menu(from: json) else {
                    plannerMessage = "Check the daily target, food names, grams and calories. You can also enter meals in Upcoming."
                    return
                }
                plannerSheet = .meals(menu)
            }
        }
    }

    private func transfer(_ work: @escaping @MainActor () async -> Void) {
        guard !transferring else { return }
        transferring = true
        plannerMessage = nil
        Task {
            defer { transferring = false }
            await work()
        }
    }
}

private struct CalculatorSurface: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: ()) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
    }
}

/// Each destination owns its own ephemeral store. No owner token, native login
/// cookie, script message handler or persistent browser history is shared.
@MainActor
private final class CalculatorHost: NSObject, ObservableObject, WKNavigationDelegate {
    let tool: PetCalculator
    let webView: WKWebView
    @Published private(set) var ready = false
    @Published private(set) var error: String?
    @Published var showNumber = false
    private(set) var phoneNumber = ""
    private var started = false
    private var rulesInstalled = false
    private var current: WKNavigation?

    init(tool: PetCalculator) {
        self.tool = tool
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.addUserScript(WKUserScript(source: PetCalculator.presentation,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        if tool == .feeding {
            config.userContentController.addUserScript(WKUserScript(source: PlannerImport.watchEdits,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.allowsLinkPreview = false
        webView.scrollView.keyboardDismissMode = .interactive
    }

    func start() {
        guard !started else { return }
        started = true
        load()
    }

    /// Native taps initiate each transfer. No script handler or owner session is
    /// exposed to the page. Only an explicitly applied kcal number goes back.
    func planner(_ script: String, arguments: [String: Any] = [:]) async -> Any? {
        guard tool == .feeding, ready, let navigation = current, tool.allows(webView.url) else { return nil }
        let value = try? await webView.callAsyncJavaScript(script, arguments: arguments,
                                                         in: nil, contentWorld: .defaultClient)
        guard ready, current === navigation, tool.allows(webView.url) else { return nil }
        return value
    }

    func load() {
        ready = false
        error = nil
        if rulesInstalled {
            let request = URLRequest(url: tool.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
            current = webView.load(request)
            if current == nil { failed() }
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "calculator-" + tool.id, encodedContentRuleList: tool.resourceRules
        ) { [weak self] rules, _ in
            guard let self else { return }
            guard let rules else { self.failed(); return }
            self.webView.configuration.userContentController.add(rules)
            self.rulesInstalled = true
            self.load()
        }
    }

    private func failed() {
        ready = false
        error = "The full calculator couldn’t load. Check your connection and try again."
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == true, action.request.httpMethod == "GET",
              !action.shouldPerformDownload, tool.allows(action.request.url) else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, action.request.url?.scheme == "tel",
               let number = action.request.url?.path, number.range(of: #"^\+?[0-9]{7,15}$"#,
                                                                  options: .regularExpression) != nil {
                phoneNumber = number
                showNumber = true
            }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame, tool.allows(response.response.url),
              let http = response.response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType == "text/html", response.canShowMIMEType else {
            decisionHandler(.cancel)
            if response.isForMainFrame { failed() }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                          ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === current, tool.allows(webView.url) else { return }
        webView.evaluateJavaScript(tool.ready) { [weak self] result, _ in
            guard let self, navigation === self.current else { return }
            if result as? Bool == true { self.ready = true }
            else { self.failed() }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation === current { failed() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if navigation === current { failed() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }
}
