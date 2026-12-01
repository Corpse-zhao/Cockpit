import SwiftUI

@main
struct E400CockpitApp: App {
    @StateObject private var central = CockpitCentral()
    /// 电池是独立的一条 BLE 链路，和控制器互不影响
    @StateObject private var bms = BmsCentral()
    /// 九号仪表投屏引擎（整屏 → H.264 → UDP 5012/5013）
    @StateObject private var caster = CockpitCastEngine()
    @AppStorage("cast_host") private var castHost = "192.168.1.1"
    @AppStorage("cast_auto") private var castAuto = false
    @AppStorage("theme_id") private var themeID = ThemePreset.pink.rawValue
    @AppStorage("tutorial_seen") private var tutorialSeen = false
    @State private var showTutorial = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                if caster.effectiveCastMode {
                    // 投屏模式：整屏只放仪表盘，不要底部标签栏。
                    // 标签栏会吃掉屏底约 12% 的纵向空间，三个大圆就没地方放。
                    // 退出用仪表盘左上角那颗淡胶囊：投到仪表上正好被九号固件
                    // 那条系统栏（电量/时间）压住，仪表上看不见。
                    DashboardView()
                } else {
                    TabView {
                        DashboardView()
                            .tabItem { Label("仪表", systemImage: "speedometer") }
                            // 仪表背景已经画到屏幕最底边，底栏再糊一层材质就成了
                            // 「黑条压在画面上」，反而不像全屏
                            .toolbarBackground(.hidden, for: .tabBar)
                        ConsoleView()
                            .tabItem { Label("数据台", systemImage: "terminal") }
                        SettingsView()
                            .tabItem { Label("设置", systemImage: "gearshape") }
                    }
                }
            }
            .environmentObject(central)
            .environmentObject(bms)
            .environmentObject(caster)
            .preferredColorScheme(.dark)
            .tint(ThemeStore.preset(for: themeID).accent)
            // 首次启动弹一次教程，看完（或关了 App）就不再打扰
            .fullScreenCover(isPresented: $showTutorial) {
                TutorialView()
            }
            .onAppear {
                if !tutorialSeen { showTutorial = true }
                // 自动探活：App 打开后就开始找仪表，仪表进接收态回 pong 即自动开投
                if castAuto { caster.startProbe(host: castHost) }
            }
        }
    }
}
