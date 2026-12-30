import UIKit
import WebKit
import AVFoundation
import Speech
import SwiftUI

// MuseCar — a light, separate Muse client for CarPlay (iOS 17.0, TrollStore).
// Phone scene: sign in to muse.ai. CarPlay scene: full direct-touch window
// (same proven approach as Magicibox build 85+), floating dock, custom
// Arabic/English keyboard, push-to-talk voice with spoken replies.

enum Log {
    static let key = "musecar_log"
    static func add(_ message: String) {
        var existing = UserDefaults.standard.string(forKey: key) ?? ""
        existing += "[\(Date())] \(message)\n"
        if existing.count > 20000 { existing = String(existing.suffix(20000)) }
        UserDefaults.standard.set(existing, forKey: key)
    }
    static var text: String { UserDefaults.standard.string(forKey: key) ?? "No log" }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

enum MuseWeb {
    static let homeURL = URL(string: "https://muse.ai")!
    // iPhone Safari identity, set BEFORE any page loads (Magicibox lesson:
    // changing identity after load breaks sign-in).
    static let safariUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    // DOM bridge. muse.ai markup is not public/stable, so every lookup is a
    // heuristic with fallbacks; failures are reported to native code instead
    // of being silently swallowed.
    static let bridgeJS = """
      function hideBlue(){document.querySelectorAll('*').forEach(function(e){var r=e.getBoundingClientRect();var c=getComputedStyle(e).backgroundColor;if(r.bottom>innerHeight-80&&r.width>innerWidth*0.5&&r.height>20&&r.height<80&&/rgb\((0|30|50|59|37),\s*(100|120|130|180|99),\s*(255|246|235)\)/.test(c))e.style.display='none';});}new MutationObserver(hideBlue).observe(document.documentElement,{childList:true,subtree:true});setInterval(hideBlue,1000);

    (function(){
      if (window.__museCar) return;
      function post(type, data){ try{ window.webkit.messageHandlers.museCar.postMessage(Object.assign({type:type}, data||{})); }catch(e){} }
      function visible(el){ if(!el) return false; var r=el.getBoundingClientRect(); var s=getComputedStyle(el);
        return r.width>40 && r.height>18 && s.display!=='none' && s.visibility!=='hidden'; }
      function composer(){
        var sels=['textarea','[contenteditable="true"]','[role="textbox"]','input[type="text"]'];
        var best=null, bestScore=-1;
        for (var i=0;i<sels.length;i++){
          var els=document.querySelectorAll(sels[i]);
          for (var j=0;j<els.length;j++){
            var el=els[j]; if(!visible(el)) continue;
            var hint=((el.getAttribute('placeholder')||'')+' '+(el.getAttribute('aria-label')||'')).toLowerCase();
            var score=el.getBoundingClientRect().bottom;
            if(/message|ask|chat|reply|رسالة|اسأل/.test(hint)) score+=100000;
            if(el.tagName==='TEXTAREA') score+=5000;
            if(score>bestScore){bestScore=score;best=el;}
          }
        }
        return best;
      }
      function setNativeValue(el, value){
        if(el.isContentEditable){ el.focus(); document.execCommand('selectAll',false,null);
          document.execCommand('insertText',false,value); return; }
        var proto = el.tagName==='TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        var setter = Object.getOwnPropertyDescriptor(proto,'value').set;
        setter.call(el, value);
        el.dispatchEvent(new Event('input',{bubbles:true}));
        el.dispatchEvent(new Event('change',{bubbles:true}));
      }
      function sendButton(){
        var btns=document.querySelectorAll('button,[role="button"]');
        var best=null;
        for (var i=0;i<btns.length;i++){
          var b=btns[i]; if(!visible(b)||b.disabled) continue;
          var hint=((b.getAttribute('aria-label')||'')+' '+(b.title||'')+' '+(b.textContent||'')).toLowerCase();
          if(/send|إرسال|ارسال/.test(hint)) return b;
        }
        var el=composer(); if(el){ var r=el.getBoundingClientRect(); var cand=null,cs=-1;
          for(var k=0;k<btns.length;k++){ var c=btns[k]; if(!visible(c)||c.disabled) continue; var cr=c.getBoundingClientRect();
            if(cr.bottom>r.top-80 && cr.top<r.bottom+80 && cr.left>r.left){ var sc=cr.left+cr.bottom; if(sc>cs){cs=sc;cand=c;} } }
          if(cand) return cand; }
        return best;
      }
      function textBlocks(){
        var raw=(document.body?document.body.innerText:'')||'';
        return raw.split(String.fromCharCode(10)).map(function(x){return x.trim();}).filter(function(x){return x.length>=2;});
      }
      var baseline=[], watching=false, timer=null, sentText="", lastFresh="", stable=0; setInterval(function(){ document.querySelectorAll('button').forEach(function(b){var l=(b.getAttribute('aria-label')||'').toLowerCase(); if((l.indexOf('play')>-1||l.indexOf('تشغيل')>-1)&&!b.__played){b.__played=true;b.click();}}); document.querySelectorAll('audio').forEach(function(a){ if(!a.__played){a.__played=true; a.muted=false; a.volume=1; a.play().catch(function(){});} }); if(watching){ checkReply(); var bs=textBlocks(); post('diag',{n:bs.length,last:(bs[bs.length-1]||'').slice(0,120)}); } },5000);
      function checkReply(){
        var blocks=textBlocks();
        var fresh=blocks.filter(function(t){ return baseline.indexOf(t)===-1 && t!==sentText && t.toLowerCase()!=='assistant'; });
        if(!fresh.length) return;
        var joined=fresh.join('. ');
        if(joined===lastFresh){ stable++; } else { lastFresh=joined; stable=0; return; }
        if(stable<1) return;
        watching=false;
        post('reply',{text:joined.slice(0,4000)});
      }
      window.__museCar={
        focusComposer:function(){ var el=composer(); if(el){el.focus(); post('composer',{found:true});}
          else post('composer',{found:false}); },
        insertText:function(text){ var el=composer(); if(!el){post('inject',{ok:false});return;}
          el.focus();
          if(!document.execCommand('insertText',false,text)){
            setNativeValue(el,(el.value||el.innerText||'')+text);
          }
          post('inject',{ok:true}); },
        backspace:function(){ var el=composer(); if(!el) return; el.focus();
          if(!document.execCommand('delete',false,null)){
            var v=el.value||el.innerText||''; setNativeValue(el,v.slice(0,-1)); } },
        setAndSend:function(text){ text=text+" (رد بالعامي وباختصار)";
          var tries=0;
          function attempt(){
            var el=composer();
            if(!el){ if(++tries<20){ setTimeout(attempt,500); } else post('inject',{ok:false}); return; }
            doSend(el);
          }
          function doSend(el){
          baseline=textBlocks(); watching=true; sentText=text; lastFresh=""; stable=0;
          setNativeValue(el,text);
          setTimeout(function(){
            ['keydown','keypress','keyup'].forEach(function(k){
              el.dispatchEvent(new KeyboardEvent(k,{key:'Enter',code:'Enter',keyCode:13,which:13,bubbles:true,cancelable:true}));
            });
            setTimeout(function(){
              var v=(el.value||el.innerText||'').trim();
              post('inject',{ok:true,sent:v.length===0});
              if(el.blur) el.blur();
            },600);
          },250);
          }
          attempt();
        },
        sendCurrent:function(note){
          baseline=textBlocks(); watching=true; sentText=note||""; lastFresh=""; stable=0;
          var el0=composer();
          if(el0&&note){ el0.focus(); document.execCommand('insertText',false,note); }
          var b=sendButton();
          if(b){ b.click(); post('inject',{ok:true,sent:true}); return; }
          var el=composer();
          if(el){ ['keydown','keypress','keyup'].forEach(function(k){
            el.dispatchEvent(new KeyboardEvent(k,{key:'Enter',code:'Enter',keyCode:13,which:13,bubbles:true})); }); }
          post('inject',{ok:!!el,sent:false});
        },
        readLast:function(){
          var blocks=textBlocks();
          if(blocks.length) post('reply',{text:blocks[blocks.length-1].slice(0,4000)});
          else post('reply',{text:''});
        }
      };
      document.addEventListener('focusin',function(e){
        var el=e.target;
        if(el && (el.tagName==='TEXTAREA'||el.tagName==='INPUT'||el.isContentEditable)) post('composer',{found:true});
      },true);
      new MutationObserver(function(){
        if(!watching) return;
        clearTimeout(timer); timer=setTimeout(checkReply,3000);
      }).observe(document.documentElement,{childList:true,subtree:true,characterData:true});
    })();
    """

    static func makeWebView(handler: WKScriptMessageHandler) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // shared phone/car session
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.userContentController.add(handler, name: "museCar")
        config.userContentController.addUserScript(
            WKUserScript(source: bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = safariUA // before load, always
        webView.allowsBackForwardNavigationGestures = true
        webView.isUserInteractionEnabled = true
        return webView
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Log.add("didFinishLaunching")
        return true
    }
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: connectingSceneSession.configuration.name,
                             sessionRole: connectingSceneSession.role)
    }
}

final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = UIHostingController(rootView: PhoneHomeView())
        w.makeKeyAndVisible()
        window = w
    }
}

final class CarPlaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        Log.add("carplay window scene willConnect")
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = CarViewController()
        w.isUserInteractionEnabled = true
        w.rootViewController?.view.isUserInteractionEnabled = true
        w.makeKeyAndVisible()
        window = w
    }
}

// MARK: - Phone interface (sign-in happens here only)

final class PhoneWebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private var webView: WKWebView!
    var onClose: (() -> Void)?
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        webView = MuseWeb.makeWebView(handler: self)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        let bar = UIStackView()
        bar.axis = .horizontal
        bar.spacing = 16
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        let close = UIButton(type: .system)
        close.setTitle("Done", for: .normal)
        close.addAction(UIAction { [weak self] _ in self?.onClose?(); self?.dismiss(animated: true) },
                        for: .touchUpInside)
        let home = UIButton(type: .system)
        home.setTitle("Muse Home", for: .normal)
        home.addAction(UIAction { [weak self] _ in
            self?.webView.load(URLRequest(url: MuseWeb.homeURL))
        }, for: .touchUpInside)
        bar.addArrangedSubview(close)
        bar.addArrangedSubview(home)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        webView.load(URLRequest(url: MuseWeb.homeURL))
    }
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {}
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        // OAuth / sign-in popups load in the same view instead of vanishing.
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let scheme = navigationAction.request.url?.scheme,
           !["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
}

struct PhoneWebSheet: UIViewControllerRepresentable {
    var onClose: () -> Void
    func makeUIViewController(context: Context) -> PhoneWebViewController {
        let vc = PhoneWebViewController()
        vc.onClose = onClose
        return vc
    }
    func updateUIViewController(_ uiViewController: PhoneWebViewController, context: Context) {}
}

struct PhoneHomeView: View {
    @State private var showWeb = false
    @State private var sessionStatus = "Checking session…"
    @State private var voiceStatus = ""
    @State private var showLog = false
    @AppStorage("voiceLanguage") private var voiceLanguage = "m"

    var body: some View {
        NavigationView {
            Form {
                Section("Muse account") {
                    Text(sessionStatus).font(.footnote).foregroundColor(.secondary)
                    Button("Sign in / Open Muse on iPhone") { showWeb = true }
                    Text("Sign in here once. The same session is used on the car screen.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                Section("Voice") {
                    Picker("Voice", selection: $voiceLanguage) {
                        Text("رجل / Man").tag("m")
                        Text("امرأة / Woman").tag("f")
                    }
                    Button("Allow microphone & speech recognition") { requestVoicePermissions() }
                    if !voiceStatus.isEmpty {
                        Text(voiceStatus).font(.footnote).foregroundColor(.secondary)
                    }
                }
                Section("Car screen") {
                    Text("Connect CarPlay and open MuseCar. Touch works directly; speak with the voice button, and the reply plays automatically. Recognition switches between Arabic and English on its own.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                Section {
                    Button("View log") { showLog = true }
                }
            }
            .navigationTitle("MuseCar")
            .sheet(isPresented: $showWeb, onDismiss: refreshSession) {
                PhoneWebSheet(onClose: refreshSession)
            }
            .sheet(isPresented: $showLog) {
                NavigationView {
                    ScrollView {
                        Text(Log.text).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle("Log")
                    .toolbar {
                        Button("Copy") { UIPasteboard.general.string = Log.text }
                        Button("Clear") { Log.clear() }
                    }
                }
            }
            .onAppear { if voiceLanguage != "m" && voiceLanguage != "f" { voiceLanguage = voiceLanguage.hasSuffix("f") ? "f" : "m" }; refreshSession() }
        }
    }

    private func refreshSession() {
        // Heuristic only: presence of muse.ai cookies suggests a session,
        // it does not prove the account is signed in.
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let has = cookies.contains {
                $0.domain.contains("muse.ai") || $0.domain.contains("meta.ai")
            }
            DispatchQueue.main.async {
                sessionStatus = has
                    ? "Signed in ✓"
                    : "No Muse session found yet. Sign in below first."
            }
        }
    }

    private func requestVoicePermissions() {
        AVAudioSession.sharedInstance().requestRecordPermission { mic in
            SFSpeechRecognizer.requestAuthorization { speech in
                DispatchQueue.main.async {
                    voiceStatus = "Microphone: \(mic ? "allowed" : "denied") • Speech: \(speech == .authorized ? "allowed" : "denied")"
                    Log.add("voice permissions mic=\(mic) speech=\(speech.rawValue)")
                }
            }
        }
    }
}

// MARK: - Voice (push-to-talk dictation + spoken replies)

final class VoiceEngine: NSObject, AVSpeechSynthesizerDelegate {
    var onTranscript: ((String, Bool) -> Void)?
    var onError: ((String) -> Void)?
    var onSpeakingChanged: ((Bool) -> Void)?
    private let audioEngine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var task2: SFSpeechRecognitionTask?
    private var request2: SFSpeechAudioBufferRecognitionRequest?
    private var arText = ""
    private var enText = ""
    private let synthesizer = AVSpeechSynthesizer()
    private(set) var isRecording = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var language: String {
        (UserDefaults.standard.string(forKey: "voiceLanguage") ?? "ar").hasPrefix("ar") ? "ar" : "en"
    }

    func bestText() -> String {
        let hasArabic = arText.unicodeScalars.contains { $0.value >= 0x600 && $0.value <= 0x6FF }
        if hasArabic && arText.count >= 2 { return arText }
        return enText.isEmpty ? arText : enText
    }
    func startRecording() {
        guard !isRecording else { return }
        let locale = Locale(identifier: "ar-SA")
        recognizer = SFSpeechRecognizer(locale: locale)
        guard let recognizer = recognizer, recognizer.isAvailable else {
            onError?("Speech recognition is not available for \(locale.identifier) right now.")
            return
        }
        stopSpeaking()
        let session = AVAudioSession.sharedInstance()
        do {
            // .playAndRecord so the car microphone route can be used when
            // CarPlay provides one; falls back to the iPhone microphone.
            try session.setCategory(.playAndRecord, mode: .voiceChat,
                                    options: [.allowBluetooth, .defaultToSpeaker, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            onError?("Audio session failed: \(error.localizedDescription)")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.request = request
        let request2 = SFSpeechAudioBufferRecognitionRequest()
        request2.shouldReportPartialResults = true
        self.request2 = request2
        arText = ""; enText = ""
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer); request2.append(buffer)
        }
        audioEngine.prepare()
        do { try audioEngine.start() } catch {
            onError?("Microphone failed to start: \(error.localizedDescription)")
            return
        }
        isRecording = true
        if let enRec = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), enRec.isAvailable {
            task2 = enRec.recognitionTask(with: request2) { [weak self] result, _ in
                guard let self = self, let result = result else { return }
                self.enText = result.bestTranscription.formattedString
                let text = self.bestText()
                DispatchQueue.main.async { self.onTranscript?(text, false) }
            }
        }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                self.arText = result.bestTranscription.formattedString
                let text = self.bestText()
                DispatchQueue.main.async { self.onTranscript?(text, result.isFinal) }
                if result.isFinal { self.stopRecording() }
            }
            if let error = error {
                Log.add("speech error \(error.localizedDescription)")
                DispatchQueue.main.async { self.onError?("Speech error. Try again.") }
                self.stopRecording()
            }
        }
        Log.add("voice recording started lang=\(language) route=\(session.currentRoute.inputs.map { $0.portName })")
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        request2?.endAudio()
        task2?.finish()
        request = nil
        task = nil
        request2 = nil
        task2 = nil
    }

    func speak(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio,
                                 options: [.duckOthers, .allowBluetooth])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = AVSpeechSynthesisVoice(language: language == "ar" ? "ar-SA" : "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
        onSpeakingChanged?(true)
    }

    func stopSpeaking() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        onSpeakingChanged?(false)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onSpeakingChanged?(false)
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onSpeakingChanged?(false)
    }
}

// MARK: - Car interface (direct-touch window + floating dock + keyboard)

final class CarViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private var webView: WKWebView!
    private let dock = UIStackView()
    private let handle = UIButton(type: .system)
    private let banner = UILabel()
    private let keyboardBar = UIStackView()
    private var arabicKeyboard = true
    private var dockTimer: Timer?
    private let voice = VoiceEngine()
    private var voiceButton: UIButton!
    private var stopButton: UIButton!
    private var lastTranscript = ""
    private var awaitingReply = false
    private var suppressComposerKeyboardUntil = Date.distantPast

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Log.add("car webview make"); webView = MuseWeb.makeWebView(handler: self); Log.add("car webview made")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.backgroundColor = .white
        webView.isOpaque = true
        webView.overrideUserInterfaceStyle = .light
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.isScrollEnabled = true
        webView.pageZoom = 1.0
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        Log.add("car setupBanner()"); setupBanner()
        Log.add("car setupDock()"); setupDock()
        Log.add("car keyboardBar.isHidden = true // keyboard removed"); keyboardBar.isHidden = true // keyboard removed
        Log.add("car setupHandle()"); setupHandle()
        Log.add("car wireVoice()"); wireVoice()
        webView.load(URLRequest(url: MuseWeb.homeURL))
        showDock(autoHide: true)
    }

    // MARK: Floating dock (Back / Home / Keyboard / Voice / Stop)

    private func dockButton(_ icon: String, _ action: @escaping () -> Void) -> UIButton {
        var cfg = UIButton.Configuration.filled()
        cfg.image = UIImage(systemName: icon)
        cfg.baseBackgroundColor = UIColor(white: 0.45, alpha: 1)
        cfg.baseForegroundColor = .white
        cfg.cornerStyle = .capsule
        let b = UIButton(configuration: cfg)
        b.widthAnchor.constraint(equalToConstant: 64).isActive = true
        b.heightAnchor.constraint(equalToConstant: 48).isActive = true
        b.addAction(UIAction { [weak self] _ in action(); self?.showDock(autoHide: true) },
                    for: .touchUpInside)
        return b
    }

    private func setupDock() {
        dock.axis = .horizontal
        dock.spacing = 8
        dock.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        dock.layer.cornerRadius = 30
        dock.isLayoutMarginsRelativeArrangement = true
        dock.layoutMargins = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        dock.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(dock); dock.isHidden = true
        NSLayoutConstraint.activate([
            dock.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),
            dock.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])
        dock.addArrangedSubview(dockButton("chevron.backward") { [weak self] in
            if self?.webView.canGoBack == true { self?.webView.goBack() }
        })
        dock.addArrangedSubview(dockButton("house.fill") { [weak self] in
            self?.webView.load(URLRequest(url: MuseWeb.homeURL))
        })
        voiceButton = dockButton("mic.fill") { [weak self] in self?.toggleVoice() }
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(readLastReply))
        voiceButton.addGestureRecognizer(longPress)
        dock.addArrangedSubview(voiceButton)
        dock.addArrangedSubview(dockButton("eye.slash.fill") { [weak self] in self?.togglePrivacy() })
        stopButton = dockButton("stop.fill") { [weak self] in
            self?.voice.stopSpeaking()
            self?.awaitingReply = false
        }
        stopButton.isHidden = true
        dock.addArrangedSubview(stopButton)
    }

    private func setupHandle() {
        handle.backgroundColor = UIColor.white.withAlphaComponent(0.85)
        handle.layer.cornerRadius = 3
        handle.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(handle)
        NSLayoutConstraint.activate([
            handle.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
            handle.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            handle.widthAnchor.constraint(equalToConstant: 92),
            handle.heightAnchor.constraint(equalToConstant: 22)
        ])
        handle.addAction(UIAction { [weak self] _ in self?.showDock(autoHide: true) },
                         for: .touchUpInside)
    }

    private func showDock(autoHide: Bool) {
        dock.isHidden = false
        handle.isHidden = true
        view.bringSubviewToFront(dock)
        dockTimer?.invalidate()
        if autoHide && keyboardBar.isHidden {
            dockTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
                guard let self = self, self.keyboardBar.isHidden, !self.voice.isRecording else { return }
                self.dock.isHidden = true
                self.handle.isHidden = false
                self.view.bringSubviewToFront(self.handle)
            }
        }
    }

    private func setupBanner() {
        banner.textColor = .white
        banner.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        banner.textAlignment = .center
        banner.numberOfLines = 2
        banner.font = .boldSystemFont(ofSize: 16)
        banner.isHidden = true
        banner.isUserInteractionEnabled = false
        banner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(banner)
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            banner.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            banner.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            banner.heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
        ])
    }

    private func showBanner(_ text: String, seconds: Double = 4) {
        banner.text = text
        banner.isHidden = false
        view.bringSubviewToFront(banner)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.banner.text == text { self?.banner.isHidden = true }
        }
    }

    // MARK: Keyboard (Arabic/English, inside safe area)

    private func setupKeyboard() {
        keyboardBar.axis = .vertical
        keyboardBar.semanticContentAttribute = .forceLeftToRight
        keyboardBar.spacing = 4
        keyboardBar.backgroundColor = UIColor.black.withAlphaComponent(0.88)
        keyboardBar.isHidden = true
        keyboardBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardBar)
        NSLayoutConstraint.activate([
            keyboardBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            keyboardBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            keyboardBar.bottomAnchor.constraint(equalTo: dock.topAnchor, constant: -8)
        ])
        rebuildKeys()
    }

    private func rebuildKeys() {
        keyboardBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let rows = ["1234567890"] + (arabicKeyboard
            ? ["ضصثقفغعهخحجد", "شسيبلاتنمكط", "ئءؤرلاىةوزظ"]
            : ["qwertyuiop", "asdfghjkl", "zxcvbnm"])
        for row in rows {
            let stack = UIStackView()
            stack.semanticContentAttribute = .forceLeftToRight
            stack.axis = .horizontal
            stack.spacing = 4
            stack.distribution = .fillEqually
            for ch in row { stack.addArrangedSubview(keyButton(String(ch))) }
            keyboardBar.addArrangedSubview(stack)
        }
        let bottom = UIStackView()
        bottom.axis = .horizontal
        bottom.spacing = 4
        bottom.addArrangedSubview(actionButton(arabicKeyboard ? "EN" : "AR") { [weak self] in
            guard let self = self else { return }
            self.arabicKeyboard.toggle()
            // Preserve the man/woman suffix of the chosen voice; only the
            // language part follows the keyboard.
            let current = UserDefaults.standard.string(forKey: "voiceLanguage") ?? "ar-m"
            let suffix = current.hasSuffix("f") ? "-f" : "-m"
            UserDefaults.standard.set((self.arabicKeyboard ? "ar" : "en") + suffix, forKey: "voiceLanguage")
            self.rebuildKeys()
        })
        let space = actionButton("Space") { [weak self] in self?.insertText(" ") }
        space.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
        bottom.addArrangedSubview(space)
        bottom.addArrangedSubview(actionButton("⌫") { [weak self] in
            self?.js("window.__museCar && __museCar.backspace()")
        })
        bottom.addArrangedSubview(actionButton("Send") { [weak self] in
            guard let self = self else { return }
            self.awaitingReply = true
            let voiceChoice = UserDefaults.standard.string(forKey: "voiceLanguage") ?? "ar-m"
            let note = (voiceChoice.hasSuffix("f") ? " (رد بصوت امرأة)" : " (رد بصوت رجل)") + " (رد بالعامي وباختصار)"
            let data = (try? JSONSerialization.data(withJSONObject: [note])) ?? Data()
            let json = String(data: data, encoding: .utf8) ?? "[\"\"]"
            self.js("window.__museCar && __museCar.sendCurrent(\(json)[0])")
            self.keyboardBar.isHidden = true
            self.showBanner("Sent. Long-press the mic to hear the reply.", seconds: 5)
        })
        keyboardBar.addArrangedSubview(bottom)
    }

    private func keyButton(_ title: String) -> UIButton {
        actionButton(title) { [weak self] in self?.insertText(title) }
    }

    private func actionButton(_ title: String, _ action: @escaping () -> Void) -> UIButton {
        var cfg = UIButton.Configuration.filled()
        cfg.title = title
        cfg.baseBackgroundColor = UIColor(white: 0.45, alpha: 1)
        cfg.baseForegroundColor = .white
        cfg.cornerStyle = .medium
        let b = UIButton(configuration: cfg)
        b.heightAnchor.constraint(equalToConstant: 38).isActive = true
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    private func insertText(_ text: String) {
        // Plain keystroke only. The voice-choice note is appended once,
        // at send time in toggleVoice(), never per character.
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data()
        let json = String(data: data, encoding: .utf8) ?? "[\"\"]"
        js("window.__museCar && __museCar.insertText(\(json)[0])")
    }

    private func js(_ script: String) {
        webView.evaluateJavaScript(script) { _, error in
            if let error = error { Log.add("js error \(error.localizedDescription)") }
        }
    }

    // MARK: Voice wiring

    private func wireVoice() {
        voice.onTranscript = { [weak self] text, isFinal in
            guard let self = self else { return }
            self.lastTranscript = text
            self.showBanner(text.isEmpty ? "Listening…" : text, seconds: isFinal ? 2 : 10)
        }
        voice.onError = { [weak self] message in
            self?.showBanner(message, seconds: 6)
            self?.updateVoiceButton()
        }
        voice.onSpeakingChanged = { [weak self] speaking in
            self?.stopButton.isHidden = !speaking
            if speaking { self?.showDock(autoHide: false) }
        }
    }

    private func showNativeKeyboard() {
        let field = UITextField(frame: CGRect(x: 20, y: 20, width: 300, height: 44))
        field.placeholder = "ابحث"; field.backgroundColor = .white; field.layer.cornerRadius = 22
        field.addAction(UIAction { [weak self] _ in
            let q = field.text ?? ""
            let data = (try? JSONSerialization.data(withJSONObject: [q])) ?? Data()
            let json = String(data: data, encoding: .utf8) ?? "[\"\"]"
            self?.js("window.__museCar && __museCar.setAndSend(\(json)[0])")
            field.removeFromSuperview()
        }, for: .editingDidEndOnExit)
        view.addSubview(field); field.becomeFirstResponder()
    }
    private func toggleVoice() {
        if voice.isRecording {
            voice.stopRecording()
            updateVoiceButton()
            let text = lastTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                showBanner("I did not hear anything. Try again.", seconds: 4)
                return
            }
            let alert = UIAlertController(title: "مراجعة التسجيل", message: text, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "إرسال", style: .default) { [weak self] _ in
                guard let self = self else { return }
                self.awaitingReply = true
                self.suppressComposerKeyboardUntil = Date().addingTimeInterval(3)
                let voiceChoice = UserDefaults.standard.string(forKey: "voiceLanguage") ?? "ar-m"
                let voiceNote = voiceChoice.hasSuffix("f") ? " (رد بصوت امرأة)" : " (رد بصوت رجل)"
                let data = (try? JSONSerialization.data(withJSONObject: [text + voiceNote])) ?? Data()
                let json = String(data: data, encoding: .utf8) ?? "[\"\"]"
                self.js("window.__museCar && __museCar.setAndSend(\(json)[0])")
                self.showBanner("Sent: \(text)", seconds: 5)
            })
            alert.addAction(UIAlertAction(title: "حذف", style: .destructive) { [weak self] _ in self?.lastTranscript = "" })
            present(alert, animated: true)
        } else {
            lastTranscript = ""
            voice.startRecording()
            updateVoiceButton()
            showBanner("Listening… tap the mic again to send.", seconds: 10)
            showDock(autoHide: false)
        }
    }

    private func updateVoiceButton() {
        var cfg = voiceButton.configuration
        cfg?.image = UIImage(systemName: voice.isRecording ? "mic.circle.fill" : "mic.fill")
        cfg?.baseBackgroundColor = voice.isRecording ? .systemRed : UIColor(white: 0.45, alpha: 1)
        voiceButton.configuration = cfg
    }

    private var privacyView: UIView?
    private func togglePrivacy() {
        if let v = privacyView { v.removeFromSuperview(); privacyView = nil; return }
        let v = UIView(); v.backgroundColor = UIColor(white: 0.08, alpha: 1); v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v); privacyView = v
        var cfg = UIButton.Configuration.filled(); cfg.image = UIImage(systemName: "mic.fill"); cfg.baseBackgroundColor = UIColor(white: 0.3, alpha: 1); cfg.baseForegroundColor = .white; cfg.cornerStyle = .capsule
        let mic = UIButton(configuration: cfg); mic.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(mic)
        mic.addAction(UIAction { [weak self] _ in self?.toggleVoice() }, for: .touchUpInside)
        let close = UIButton(type: .system); close.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal); close.tintColor = .gray; close.backgroundColor = .clear; close.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(close)
        close.addAction(UIAction { [weak self] _ in self?.privacyView?.removeFromSuperview(); self?.privacyView = nil }, for: .touchUpInside)
        NSLayoutConstraint.activate([v.topAnchor.constraint(equalTo: view.topAnchor), v.bottomAnchor.constraint(equalTo: view.bottomAnchor), v.leadingAnchor.constraint(equalTo: view.leadingAnchor), v.trailingAnchor.constraint(equalTo: view.trailingAnchor), mic.centerXAnchor.constraint(equalTo: v.centerXAnchor), mic.centerYAnchor.constraint(equalTo: v.centerYAnchor), mic.widthAnchor.constraint(equalToConstant: 140), mic.heightAnchor.constraint(equalToConstant: 140), close.topAnchor.constraint(equalTo: v.safeAreaLayoutGuide.topAnchor, constant: 16), close.trailingAnchor.constraint(equalTo: v.safeAreaLayoutGuide.trailingAnchor, constant: -16), close.widthAnchor.constraint(equalToConstant: 44), close.heightAnchor.constraint(equalToConstant: 44)])
    }
    @objc private func readLastReply() {
        awaitingReply = true
        js("window.__museCar && __museCar.readLast()")
    }

    // MARK: Web view delegates

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "museCar",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        switch type {
        case "composer":
            // Keyboard removed: composer tap does nothing; voice/touch only.
            Log.add("composer found=\(body["found"] ?? false)")
        case "inject":
            let ok = (body["ok"] as? Bool) ?? false
            let sent = (body["sent"] as? Bool) ?? false
            Log.add("inject ok=\(ok) sent=\(sent)")
            if !ok {
                showBanner("Could not find the message box. Open a chat first, or sign in on the iPhone.", seconds: 6)
            } else if !sent {
                showBanner("Text is in the box. Tap Send on the page if it did not send.", seconds: 6)
            }
        case "diag": Log.add("diag blocks=\(body["n"] ?? 0) last=\(body["last"] ?? "")")
        case "reply":
            let text = (body["text"] as? String) ?? ""
            Log.add("reply captured chars=\(text.count)")
            if !text.isEmpty {
                awaitingReply = false
                Log.add("reply text ignored, voice only")
            } else if awaitingReply {
                showBanner("Could not read the reply text from the page.", seconds: 5)
            }
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Log.add("web finished \(webView.url?.absoluteString ?? "")")
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Log.add("web fail \(error.localizedDescription)")
        showBanner("Page failed to load. Check connection and tap Home.", seconds: 6)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        Log.add("web provisional fail \(error.localizedDescription)")
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let scheme = navigationAction.request.url?.scheme,
           !["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }
}

// rebuild
