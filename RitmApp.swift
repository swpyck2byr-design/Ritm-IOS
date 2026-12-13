import SwiftUI

@main
struct RitmApp: App {
    @StateObject private var health = HealthStore()

    var body: some Scene {
        WindowGroup {
            TabView {
                TodayView().tabItem { Label("Сегодня", systemImage: "heart.text.square") }
                AllDataView().tabItem { Label("Все данные", systemImage: "list.bullet.rectangle") }
                CoachView().tabItem { Label("Помощник", systemImage: "bubble.left.and.bubble.right") }
                SettingsView().tabItem { Label("Настройки", systemImage: "gearshape") }
            }
            .environmentObject(health)
        }
    }
}
