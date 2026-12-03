import UIKit
import WebKit
import Capacitor

/// 웹 화면(WKWebView)을 상태바·다이내믹 아일랜드·홈 인디케이터를 뺀 안전 영역 안에만 놓는다 (2026-10-08).
///
/// 안드로이드 MainActivity.applyBars(시스템 바 높이만큼 패딩)와 같은 방식이다. 웹 CSS 는 안전 영역을 거의 모르고
/// (상단 고정 흰 헤더가 top:0), ios.contentInset 은 스크롤 내용에만 먹고 position:fixed 헤더에는 먹지 않아
/// 헤더가 상태바·다이내믹 아일랜드 밑으로 들어갔다(iPhone 17 Pro 시뮬레이터 실측).
/// CAPBridgeViewController.loadView 는 final 이고 웹뷰가 곧 루트 뷰라 웹뷰 크기를 줄일 수 없어서,
/// 브리지 화면을 이 화면의 자식으로 넣고 안전 영역에 붙인다. 바깥 여백은 흰색(헤더·상태바 글자색과 맞춤).
/// Main.storyboard 의 시작 화면이 이 클래스다.
///
/// 시작 인트로 동안의 여백 (2026-12-03 겨울 인트로): 여백이 처음부터 흰색이면 시작 화면(남색 하늘)과 인트로(AppSplash) 위·아래에
/// 흰 띠가 생긴다. 그래서 여백을 처음엔 인트로 색(bootColor)으로 칠하고 상태바 글자도 밝게 해 두었다가, 웹의 부팅 밑바탕 style
/// (<style id="ct-boot-bg">, vite.config.js 가 앱 index.html 에 넣고 AppSplash 가 인트로가 걷히기 시작할 때 지움 — 첫 렌더 오류면 main.jsx 가 지움)이
/// 문서에서 사라지면 흰색으로 돌린다. 사라짐은 짧은 간격으로 확인한다(안드로이드 MainActivity 와 같은 신호·같은 확인 스크립트).
/// 문서가 아직 안 떴으면(#root 없음) 기다리고, bootMaxSeconds 가 지나면 무조건 흰색으로(여백이 남색으로 남지 않게 — 확인 응답과 따로 건 타이머).
/// capacitor.config.json ios.backgroundColor(#0A1E31)는 Capacitor 가 웹뷰·스크롤뷰 바탕에 계속 칠해 두므로(예전 값 #ffffff),
/// 인트로가 끝나면 둘 다 흰색으로 돌린다 — 안 그러면 당겨 스크롤·키보드 때 흰 본문 뒤로 남색이 비친다(agy 지적).
class SafeAreaHostViewController: UIViewController {

    // AppBridgeViewController = CAPBridgeViewController + 앱 안 플러그인 등록(AuthSessionPlugin, 2026-10-14)
    private let bridgeViewController = AppBridgeViewController()

    // vite.config.js APP_BOOT_COLOR(#0A1E31) = capacitor.config.json ios.backgroundColor = 시작 화면 그림 맨 위 색
    private static let bootRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (10, 30, 49)
    private static let bootColor = UIColor(
        red: SafeAreaHostViewController.bootRGB.r / 255,
        green: SafeAreaHostViewController.bootRGB.g / 255,
        blue: SafeAreaHostViewController.bootRGB.b / 255,
        alpha: 1)
    // 안드로이드 MainActivity.BOOT_PROBE_JS 와 같은 글자 — 'wait'(문서 아직) · 'boot'(인트로 중) · 'done'(부팅 밑바탕 지워짐)
    static let bootProbeJS = "(function(){if(!document.getElementById('root'))return 'wait';"
        + "return document.getElementById('ct-boot-bg')?'boot':'done';})()"
    private static let bootProbeSeconds: TimeInterval = 0.12
    private static let bootMaxSeconds: TimeInterval = 10
    // 'done' 뒤 흰색으로 돌리기까지 — style 은 인트로 페이드(0.55초) 시작 때 지워져, 바로 돌리면 아직 남색인 인트로 위·아래만 먼저 하얘진다.
    // 안드로이드 MainActivity.BOOT_END_DELAY_MS 와 같게.
    private static let bootEndDelaySeconds: TimeInterval = 0.25

    // 인트로 중인가(여백 남색·상태바 글자 밝게). 시작할 때만 true, 한 번 false 가 되면 다시 켜지 않는다
    private var inBootIntro = true {
        didSet {
            guard inBootIntro != oldValue else { return }
            view.backgroundColor = inBootIntro ? SafeAreaHostViewController.bootColor : .white
            if !inBootIntro, let webView = bridgeViewController.webView {
                webView.backgroundColor = .white
                webView.scrollView.backgroundColor = .white
            }
            setNeedsStatusBarAppearanceUpdate()
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = SafeAreaHostViewController.bootColor

        addChild(bridgeViewController)
        guard let webArea = bridgeViewController.view else { return }
        webArea.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webArea)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            webArea.topAnchor.constraint(equalTo: safe.topAnchor),
            webArea.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            webArea.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            webArea.trailingAnchor.constraint(equalTo: safe.trailingAnchor)
        ])
        bridgeViewController.didMove(toParent: self)

        scheduleBootProbe()
        DispatchQueue.main.asyncAfter(deadline: .now() + SafeAreaHostViewController.bootMaxSeconds) { [weak self] in
            self?.inBootIntro = false
        }
    }

    private func scheduleBootProbe() {
        DispatchQueue.main.asyncAfter(deadline: .now() + SafeAreaHostViewController.bootProbeSeconds) { [weak self] in
            self?.probeBoot()
        }
    }

    // 웹의 부팅 밑바탕 style 이 사라졌는지 확인 — 사라졌으면(또는 웹 화면을 못 얻으면) 흰색으로, 아니면 다시 확인(상한은 viewDidLoad 의 타이머)
    private func probeBoot() {
        guard inBootIntro else { return }
        guard let webView = bridgeViewController.webView else {
            inBootIntro = false
            return
        }
        webView.evaluateJavaScript(SafeAreaHostViewController.bootProbeJS) { [weak self] result, _ in
            guard let self = self, self.inBootIntro else { return }
            if (result as? String) == "done" {
                DispatchQueue.main.asyncAfter(deadline: .now() + SafeAreaHostViewController.bootEndDelaySeconds) { [weak self] in
                    self?.inBootIntro = false
                }
            } else {
                self.scheduleBootProbe()
            }
        }
    }

    // 상태바 모양: 인트로 중엔 남색 여백 위라 밝은 글자, 끝나면 브리지 화면(capacitor.config 설정)을 따른다. 숨김·화면 방향은 늘 브리지 화면.
    override var childForStatusBarStyle: UIViewController? {
        return inBootIntro ? nil : bridgeViewController
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override var childForStatusBarHidden: UIViewController? {
        return bridgeViewController
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return bridgeViewController.supportedInterfaceOrientations
    }
}
