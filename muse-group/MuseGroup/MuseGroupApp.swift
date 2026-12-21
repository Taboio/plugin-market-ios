import SwiftUI
import UIKit

@main
struct MuseGroupApp: App {
    init() {
        // 全部融合：状态栏/导航栏/Tab栏都不自带底色、不加毛玻璃色罩，
        // 全透明透出各页单白底（白底 ignoresSafeArea 延伸到屏幕四边），
        // 无接缝、无色差、无分隔线。Tab 保留系统原生态液态玻璃胶囊，
        // 胶囊浮在延伸过来的白内容之上，不另垫底条。
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundColor = .clear
        nav.backgroundEffect = nil
        nav.shadowColor = .clear
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().compactScrollEdgeAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithTransparentBackground()
        tab.backgroundColor = .clear
        tab.backgroundEffect = nil
        tab.shadowColor = .clear
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                // 单白底定死浅色：状态栏文字深色、白底延伸全屏，
                // 系统深色模式也不会把状态栏/导航/Tab 染灰。
                .preferredColorScheme(.light)
                .background(Color.white.ignoresSafeArea())
        }
    }
}
