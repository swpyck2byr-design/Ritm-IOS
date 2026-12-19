import SwiftUI

// MARK: - Настройки: корневое меню + подстраницы

private enum SettingsPage: Hashable {
    case appearance
    case sleep
    case stretch
    case gemini
    case model
    case health
}

struct SettingsSheetView: View {
    @ObservedObject var healthManager: HealthKitManager
    @ObservedObject var aiService: AIService
    @ObservedObject var stretchNotifications: StretchNotificationManager
    @Binding var themeRaw: String

    @Environment(\.dismiss) private var dismiss

    @AppStorage("profile.name") private var userName = "Герман"
    @AppStorage("app.accent.preset") private var accentRaw: String = AppAccentPreset.emerald.rawValue
    @AppStorage("sleep.targetHours") private var targetSleepHours: Double = 8.0
    @AppStorage("sleep.wakeHour") private var wakeHour: Int = 7
    @AppStorage("sleep.wakeMinute") private var wakeMinute: Int = 30

    @State private var testResult: String? = nil
    @State private var isTesting = false
    @State private var showKey = false

    private var activeAccent: Color {
        (AppAccentPreset(rawValue: accentRaw) ?? .emerald).color
    }

    private var modelTitle: String {
        GeminiCatalog.presets.first(where: { $0.id == aiService.config.modelName })?.title
            ?? aiService.config.modelName
    }

    // MARK: Корневой экран

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    profileHeaderCard

                    menuGroup("Общие") {
                        menuRow(.appearance, title: "Оформление", icon: "circle.lefthalf.filled",
                                color: RitmTheme.sleepIndigo, value: themeRaw)
                        menuDivider
                        menuRow(.sleep, title: "Сон и долг сна", icon: "moon.stars.fill",
                                color: Color(red: 0.35, green: 0.40, blue: 0.95),
                                value: String(format: "%.1f ч", targetSleepHours))
                        menuDivider
                        menuRow(.stretch, title: "Разминка", icon: "bell.fill",
                                color: Color(red: 1.0, green: 0.55, blue: 0.30),
                                value: stretchNotifications.isEnabled
                                    ? "Каждые \(stretchNotifications.intervalHours) ч" : "Выкл")
                    }

                    menuGroup("AI") {
                        menuRow(.gemini, title: "Gemini API", icon: "key.fill",
                                color: RitmTheme.recoveryYellow,
                                value: aiService.hasKey ? "Подключён" : "Нет ключа")
                        menuDivider
                        menuRow(.model, title: "Модель AI", icon: "cpu.fill",
                                color: RitmTheme.strainBlue, value: modelTitle)
                    }

                    menuGroup("Данные") {
                        menuRow(.health, title: "Данные HealthKit", icon: "heart.text.square.fill",
                                color: RitmTheme.recoveryRed,
                                value: healthManager.isAuthorized ? "Активен" : "Не выдан")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 36)
            }
            .background {
                AuroraBackground(tint: activeAccent)
                    .ignoresSafeArea()
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") {
                        Haptics.light()
                        dismiss()
                    }
                    .font(.ritm(15, .bold))
                    .foregroundStyle(activeAccent)
                }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                destination(for: page)
            }
        }
    }

    @ViewBuilder
    private func destination(for page: SettingsPage) -> some View {
        switch page {
        case .appearance: subPage("Оформление") { themeCard; accentCard }
        case .sleep: subPage("Сон и долг сна") { sleepCard }
        case .stretch: subPage("Разминка") { stretchCard }
        case .gemini: subPage("Gemini API") { geminiCard }
        case .model: subPage("Модель AI") { modelCard }
        case .health: subPage("Данные HealthKit") { healthCard }
        }
    }

    // MARK: Строительные блоки меню

    private func menuGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.ritm(13, .semibold))
                .foregroundStyle(RitmTheme.textSecondary)
                .padding(.leading, 8)

            LiquidGlassCard(padding: 6) {
                VStack(spacing: 0) {
                    content()
                }
            }
        }
    }

    private var menuDivider: some View {
        Divider()
            .overlay(RitmTheme.subtleFill)
            .padding(.leading, 56)
    }

    private func menuRow(
        _ page: SettingsPage,
        title: String,
        icon: String,
        color: Color,
        value: String? = nil
    ) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(
                        LinearGradient(
                            colors: [color, color.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                Text(title)
                    .font(.ritm(16, .semibold))
                    .foregroundStyle(RitmTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if let value {
                    Text(value)
                        .font(.ritm(13, .medium))
                        .foregroundStyle(RitmTheme.textSecondary)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(RitmTheme.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .simultaneousGesture(TapGesture().onEnded { Haptics.selectionChanged() })
    }

    private func subPage<Content: View>(
        _ title: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 36)
        }
        .scrollDismissesKeyboard(.interactively)
        .background {
            AuroraBackground(tint: activeAccent)
                .ignoresSafeArea()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func card<Content: View>(
        tint: Color? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        LiquidGlassCard(tint: tint, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
        }
    }

    private func cardTitle(_ text: String) -> some View {
        Text(text)
            .font(.ritm(15, .bold))
            .foregroundStyle(RitmTheme.textPrimary)
    }

    // MARK: Профиль

    private var profileHeaderCard: some View {
        let initials: String = {
            let parts = userName.trimmed.split(separator: " ")
            if parts.count >= 2 {
                return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
            }
            return String(userName.trimmed.prefix(2)).uppercased()
        }()

        return LiquidGlassCard(tint: activeAccent, padding: 16) {
            HStack(spacing: 14) {
                Text(initials.isEmpty ? "Я" : initials)
                    .font(.ritm(18, .bold))
                    .foregroundStyle(.black)
                    .frame(width: 52, height: 52)
                    .background(
                        LinearGradient(
                            colors: [activeAccent, activeAccent.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 4) {
                    TextField("Имя профиля", text: $userName)
                        .font(.ritm(18, .bold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(aiService.hasKey ? RitmTheme.recoveryGreen : RitmTheme.recoveryYellow)
                            .frame(width: 7, height: 7)
                        Text(aiService.hasKey ? "Gemini подключён" : "API-ключ не задан")
                            .font(.ritm(12, .medium))
                            .foregroundStyle(RitmTheme.textSecondary)
                        Text("·")
                            .foregroundStyle(RitmTheme.textTertiary)
                        Text(healthManager.isAuthorized ? "HealthKit активен" : "HealthKit не выдан")
                            .font(.ritm(12, .medium))
                            .foregroundStyle(RitmTheme.textSecondary)
                    }
                }
                Spacer()
            }
        }
    }

    // MARK: Оформление

    private var themeCard: some View {
        card {
            cardTitle("Тема приложения")

            HStack(spacing: 10) {
                ForEach(AppThemeMode.allCases) { mode in
                    themeOption(mode)
                }
            }
        }
    }

    private func themeOption(_ mode: AppThemeMode) -> some View {
        let selected = themeRaw == mode.rawValue
        let icon: String = {
            switch mode {
            case .system: return "circle.lefthalf.filled"
            case .light: return "sun.max.fill"
            case .dark: return "moon.fill"
            }
        }()

        return Button {
            Haptics.selectionChanged()
            withAnimation(.easeInOut(duration: 0.25)) {
                themeRaw = mode.rawValue
            }
        } label: {
            VStack(spacing: 0) {
                ThemePreview(mode: mode)
                    .frame(height: 112)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundStyle(selected ? activeAccent : Color.gray.opacity(0.7))
                            .background(
                                Circle().fill(selected ? Color.white : Color.clear).padding(3)
                            )
                            .padding(6)
                    }

                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                    Text(mode.rawValue)
                        .font(.ritm(12, .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(RitmTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(RitmTheme.subtleFill)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? activeAccent : RitmTheme.subtleFill, lineWidth: selected ? 2 : 1)
            }
        }
        .buttonStyle(.pressable)
    }

    private var accentCard: some View {
        card {
            cardTitle("Акцентный цвет")

            HStack(spacing: 10) {
                ForEach(AppAccentPreset.allCases) { preset in
                    let selected = accentRaw == preset.rawValue
                    Button {
                        Haptics.selectionChanged()
                        withAnimation(.easeInOut(duration: 0.25)) {
                            accentRaw = preset.rawValue
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(preset.color)
                                .frame(width: 14, height: 14)
                            Text(preset.rawValue)
                                .font(.ritm(12, selected ? .bold : .medium))
                                .foregroundStyle(RitmTheme.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .padding(.horizontal, 6)
                        .background(selected ? preset.color.opacity(0.22) : RitmTheme.subtleFill)
                        .overlay {
                            Capsule()
                                .strokeBorder(selected ? preset.color.opacity(0.85) : Color.clear, lineWidth: 1.2)
                        }
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    // MARK: Сон

    private var sleepCard: some View {
        card(tint: RitmTheme.sleepIndigo) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Норма сна")
                        .font(.ritm(14, .semibold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Text("Используется для расчёта накопленного долга")
                        .font(.ritm(12))
                        .foregroundStyle(RitmTheme.textSecondary)
                }
                Spacer()
                Text(String(format: "%.1f ч", targetSleepHours))
                    .font(.ritm(15, .bold).monospacedDigit())
                    .foregroundStyle(RitmTheme.sleepIndigo)
                Stepper("", value: $targetSleepHours, in: 6.5...9.5, step: 0.5)
                    .labelsHidden()
            }

            Divider().overlay(RitmTheme.subtleFill)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Время подъёма")
                        .font(.ritm(14, .semibold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Text("Базовый ориентир для рекомендации отбоя")
                        .font(.ritm(12))
                        .foregroundStyle(RitmTheme.textSecondary)
                }
                Spacer()
                Text(String(format: "%02d:%02d", wakeHour, wakeMinute))
                    .font(.ritm(15, .bold).monospacedDigit())
                    .foregroundStyle(RitmTheme.textPrimary)
                Stepper("", value: $wakeHour, in: 5...11)
                    .labelsHidden()
            }
        }
    }

    // MARK: Разминка

    private var stretchCard: some View {
        card(tint: RitmTheme.recoveryGreen) {
            Toggle(isOn: Binding(
                get: { stretchNotifications.isEnabled },
                set: { newValue in
                    Haptics.light()
                    if newValue {
                        Task { await stretchNotifications.enableAndRequestPermission() }
                    } else {
                        stretchNotifications.isEnabled = false
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Напоминать размяться")
                        .font(.ritm(14, .semibold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Text("Уведомления с 10:00 до 20:00")
                        .font(.ritm(12))
                        .foregroundStyle(RitmTheme.textSecondary)
                }
            }
            .tint(activeAccent)

            if stretchNotifications.isEnabled {
                Divider().overlay(RitmTheme.subtleFill)
                HStack {
                    Text("Интервал")
                        .font(.ritm(14, .medium))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Spacer()
                    Text("Каждые \(stretchNotifications.intervalHours) ч")
                        .font(.ritm(14, .bold).monospacedDigit())
                        .foregroundStyle(activeAccent)
                    Stepper("", value: $stretchNotifications.intervalHours, in: 1...4)
                        .labelsHidden()
                }
            }

            if stretchNotifications.permissionDenied {
                Text("Доступ к уведомлениям запрещён в настройках iPhone.")
                    .font(.ritm(12, .medium))
                    .foregroundStyle(RitmTheme.recoveryRed)
            }
        }
    }

    // MARK: Gemini

    private var geminiCard: some View {
        card(tint: RitmTheme.recoveryYellow) {
            HStack(spacing: 8) {
                Group {
                    if showKey {
                        TextField("API-ключ Gemini", text: $aiService.config.apiKey)
                    } else {
                        SecureField("API-ключ Gemini", text: $aiService.config.apiKey)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.ritm(14))
                .foregroundStyle(RitmTheme.textPrimary)

                Button {
                    showKey.toggle()
                } label: {
                    Image(systemName: showKey ? "eye.slash" : "eye")
                        .foregroundStyle(RitmTheme.textSecondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RitmTheme.subtleFill)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(spacing: 10) {
                Button {
                    Haptics.light()
                    isTesting = true
                    testResult = nil
                    Task {
                        let err = await aiService.testConnection()
                        testResult = err ?? "Подключено успешно!"
                        isTesting = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isTesting {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "bolt.shield.fill")
                        }
                        Text("Проверить")
                    }
                    .font(.ritm(13, .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(activeAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressable)
                .disabled(isTesting)

                Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.right.square")
                        Text("AI Studio")
                    }
                    .font(.ritm(13, .semibold))
                    .foregroundStyle(RitmTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RitmTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }

            if let testResult {
                Text(testResult)
                    .font(.ritm(12, .semibold))
                    .foregroundStyle(testResult.contains("успешно") ? RitmTheme.recoveryGreen : RitmTheme.recoveryRed)
            }
        }
    }

    private var modelCard: some View {
        card(tint: RitmTheme.strainBlue) {
            ForEach(GeminiCatalog.presets) { option in
                let isSelected = aiService.config.modelName == option.id
                Button {
                    Haptics.selectionChanged()
                    aiService.config.modelName = option.id
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(.ritm(14, .semibold))
                                .foregroundStyle(RitmTheme.textPrimary)
                            Text(option.subtitle)
                                .font(.ritm(12))
                                .foregroundStyle(RitmTheme.textSecondary)
                        }
                        Spacer()
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18))
                            .foregroundStyle(isSelected ? activeAccent : RitmTheme.textTertiary)
                    }
                    .padding(12)
                    .background(isSelected ? activeAccent.opacity(0.14) : RitmTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressable)
            }
        }
    }

    // MARK: HealthKit

    private var healthCard: some View {
        card(tint: RitmTheme.recoveryRed) {
            profileRow("Пол", value: healthManager.profile.biologicalSex)
            Divider().overlay(RitmTheme.subtleFill)
            profileRow("Возраст", value: healthManager.profile.age.map { "\($0) лет" } ?? "—")
            Divider().overlay(RitmTheme.subtleFill)
            profileRow("Вес", value: healthManager.profile.weightKg.map { String(format: "%.1f кг", $0) } ?? "—")
            Divider().overlay(RitmTheme.subtleFill)
            profileRow("Рост", value: healthManager.profile.heightCm.map { String(format: "%.0f см", $0) } ?? "—")
        }
    }

    private func profileRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.ritm(14, .medium))
                .foregroundStyle(RitmTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.ritm(14, .semibold).monospacedDigit())
                .foregroundStyle(RitmTheme.textPrimary)
        }
    }
}

// MARK: - Превью темы (мини-экран с кольцами)

private struct ThemePreview: View {
    let mode: AppThemeMode

    private func miniScreen(dark: Bool) -> some View {
        let bg = dark
            ? Color(red: 0.03, green: 0.035, blue: 0.05)
            : Color(red: 0.94, green: 0.955, blue: 0.98)
        let card = dark ? Color.white.opacity(0.08) : Color.white
        let line = dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10)

        return ZStack {
            bg
            VStack(spacing: 9) {
                Capsule()
                    .fill(line)
                    .frame(width: 44, height: 5)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    ring(RitmTheme.recoveryYellow, track: line)
                    ring(RitmTheme.recoveryGreen, track: line)
                    ring(RitmTheme.strainBlue, track: line)
                }
                .padding(8)
                .background(card)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Capsule()
                    .fill(line)
                    .frame(height: 4)
            }
            .padding(10)
        }
    }

    private func ring(_ color: Color, track: Color) -> some View {
        ZStack {
            Circle().stroke(track, lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: 0.7)
                .stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
    }

    var body: some View {
        switch mode {
        case .light:
            miniScreen(dark: false)
        case .dark:
            miniScreen(dark: true)
        case .system:
            ZStack {
                miniScreen(dark: false)
                miniScreen(dark: true)
                    .mask {
                        HStack(spacing: 0) {
                            Color.clear
                            Color.black
                        }
                    }
            }
        }
    }
}
