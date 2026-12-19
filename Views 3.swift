import SwiftUI
import Charts
import PhotosUI
import UIKit
import WidgetKit

// MARK: - Навигация

enum AppTab: String, CaseIterable, Hashable {
    case home = "Главная"
    case journal = "Журнал"
    case fitness = "Фитнес"
    case biology = "Биология"

    var icon: String {
        switch self {
        case .home: return "circle.hexagongrid.fill"
        case .journal: return "book.closed.fill"
        case .fitness: return "flame.fill"
        case .biology: return "waveform.path.ecg"
        }
    }
}

struct MainTabView: View {
    @Binding var incomingDeepLink: URL?

    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var healthManager = HealthKitManager()
    @StateObject private var aiService = AIService()
    @StateObject private var journalStore = JournalStore()
    @StateObject private var streakManager = WorkoutStreakManager()
    @StateObject private var stretchNotifications = StretchNotificationManager()

    @AppStorage("app.theme.mode") private var themeRaw: String = AppThemeMode.dark.rawValue
    @State private var selection: AppTab = .home
    @State private var visitedTabs: Set<AppTab> = [.home]
    @State private var showCoachSheet = false
    @State private var showQuickActionSheet = false
    @State private var showSettingsSheet = false
    @State private var pendingCoachPrompt: String? = nil
    @State private var lastWidgetReloadAt: Date = .distantPast
    @State private var dragTranslation: CGFloat = 0
    @State private var isDraggingDock = false

    init(incomingDeepLink: Binding<URL?> = .constant(nil)) {
        self._incomingDeepLink = incomingDeepLink
    }

    private var currentTheme: AppThemeMode {
        AppThemeMode(rawValue: themeRaw) ?? .dark
    }

    private var auroraTint: Color {
        switch selection {
        case .home: return RitmTheme.recoveryColor(for: healthManager.scores.recovery)
        case .journal: return RitmTheme.accent
        case .fitness: return RitmTheme.strainBlue
        case .biology: return RitmTheme.sleepIndigo
        }
    }

    private func openCoach(_ prompt: String) {
        pendingCoachPrompt = prompt
        showCoachSheet = true
    }

    private func handleIncomingURL(_ url: URL) {
        if let prompt = WidgetDeepLink.parseCoachPrompt(from: url) {
            openCoach(prompt)
        }
    }

    private func syncAllDerivedState(reloadWidget: Bool = true) {
        journalStore.syncMorningOutcome(
            recovery: healthManager.scores.recovery,
            sleepScore: healthManager.scores.sleepScore,
            sleepHours: healthManager.scores.sleepHours,
            deepSleepHours: healthManager.scores.deepSleepHours
        )
        streakManager.recalculate(
            workouts: healthManager.workouts,
            recovery: healthManager.scores.recovery
        )
        syncWidgetSnapshot(reloadTimeline: reloadWidget)
    }

    private func syncWidgetSnapshot(reloadTimeline: Bool = true) {
        let debt = SleepDebtEngine.calculate(
            nights: healthManager.sleepNights,
            todayStrain: healthManager.scores.strain
        )
        let manualStress = journalStore.currentEntry.numericValues["stress"]
        let stress = StressScoreEngine.calculate(
            hrvLatest: healthManager.scores.hrvLatest,
            hrvBaseline: healthManager.scores.hrvBaseline,
            rhrLatest: healthManager.scores.rhrLatest,
            rhrBaseline: healthManager.scores.rhrBaseline,
            recovery: healthManager.scores.recovery,
            sleepDebtHours: debt.accumulatedDebtHours,
            cardioLoad: healthManager.scores.cardioLoad,
            journalStressScale: manualStress
        )
        let goal = DailyGoalEngine.buildGoal(
            recovery: healthManager.scores.recovery,
            stress: stress,
            sleepDebt: debt,
            stepsToday: healthManager.scores.stepsToday,
            streakSnapshot: streakManager.snapshot
        )
        let capsules: [WidgetMetricCapsule] = healthManager.monitorMetrics.prefix(3).map { m in
            let pos: Double = {
                guard let v = m.latestValue, let lo = m.baselineMin, let hi = m.baselineMax, hi > lo else { return 0.5 }
                return min(1.0, max(0.0, (v - lo) / (hi - lo)))
            }()
            return WidgetMetricCapsule(
                id: m.id,
                title: m.title,
                valueText: m.formattedValueOnly,
                unitText: m.unitString,
                normalizedPosition: pos,
                isInRange: m.isWithinNormalRange
            )
        }
        let series: [WidgetStressPoint] = healthManager.scores.daytimeStressSeries.suffix(8).enumerated().map { idx, pt in
            WidgetStressPoint(hourIndex: idx, score: pt.stressScore)
        }
        let snap = SportWidgetSnapshot(
            updatedAt: Date(),
            recovery: healthManager.scores.recovery,
            strain: healthManager.scores.strain,
            sleepScore: healthManager.scores.sleepScore,
            sleepHours: healthManager.scores.sleepHours ?? healthManager.sleepNight.asleepHours,
            stressScore: stress.score,
            stressZoneTitle: stress.zone.title,
            sleepDebtHours: debt.accumulatedDebtHours,
            recommendedBedtimeText: debt.recommendedBedtimeText,
            streakDays: streakManager.snapshot.currentStreak,
            isTodayCompleted: streakManager.snapshot.isTodayCompleted,
            isTodayRestDay: streakManager.snapshot.isTodayRestDay,
            miniGoalTitle: goal.title,
            miniGoalProgress: goal.progress,
            coachHookTitle: "Спросить AI-коуча про \(stress.zone.title.lowercased()) стресс и план дня",
            coachHookPrompt: "Мой стресс \(stress.score)/100 (\(stress.zone.title)), восстановление \(healthManager.scores.recovery.map { "\($0)%" } ?? "—"), долг сна \(String(format: "%.1f", debt.accumulatedDebtHours)) ч. Что сделать дальше?",
            coachModelBadge: aiService.config.modelName,
            monitorCapsules: capsules,
            stressSeries: series
        )
        WidgetSnapshotStore.save(snap)

        guard reloadTimeline else { return }
        let now = Date()
        if now.timeIntervalSince(lastWidgetReloadAt) >= 15 {
            lastWidgetReloadAt = now
            Task.detached(priority: .utility) {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: AppTab) -> some View {
        switch tab {
        case .home:
            HomeDashboardView(
                healthManager: healthManager,
                aiService: aiService,
                journalStore: journalStore,
                streakManager: streakManager,
                onOpenCoach: { openCoach($0) },
                onOpenSettings: { showSettingsSheet = true },
                onDataRefreshed: { syncAllDerivedState(reloadWidget: true) }
            )
        case .journal:
            JournalTabView(
                healthManager: healthManager,
                journalStore: journalStore,
                aiService: aiService,
                onOpenCoach: { openCoach($0) }
            )
        case .fitness:
            FitnessTabView(
                healthManager: healthManager,
                aiService: aiService,
                journalStore: journalStore,
                streakManager: streakManager,
                onOpenCoach: { openCoach($0) }
            )
        case .biology:
            BiologyTabView(
                healthManager: healthManager,
                aiService: aiService,
                journalStore: journalStore,
                onOpenCoach: { openCoach($0) }
            )
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                ForEach(AppTab.allCases, id: \.self) { tab in
                    if visitedTabs.contains(tab) {
                        let isActive = selection == tab
                        tabContent(tab)
                            .opacity(isActive ? 1 : 0)
                            .allowsHitTesting(isActive)
                            .accessibilityHidden(!isActive)
                            .zIndex(isActive ? 1 : 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            floatingBottomDock
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .background {
            AuroraBackground(tint: auroraTint)
                .ignoresSafeArea()
        }
        .preferredColorScheme(currentTheme.colorScheme)
        .onChange(of: incomingDeepLink) { _, newURL in
            if let url = newURL {
                incomingDeepLink = nil
                handleIncomingURL(url)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                syncWidgetSnapshot(reloadTimeline: false)
            }
        }
        .onChange(of: healthManager.isLoading) { _, loading in
            if !loading {
                syncAllDerivedState(reloadWidget: true)
            }
        }
        .sheet(isPresented: $showCoachSheet) {
            AICoachSheetView(
                healthManager: healthManager,
                aiService: aiService,
                journalStore: journalStore,
                pendingPrompt: $pendingCoachPrompt,
                onOpenSettings: {
                    showCoachSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showSettingsSheet = true
                    }
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showQuickActionSheet) {
            QuickAIEntrySheet(
                aiService: aiService,
                journalStore: journalStore
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsSheetView(
                healthManager: healthManager,
                aiService: aiService,
                stretchNotifications: stretchNotifications,
                themeRaw: $themeRaw
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .task {
            if let url = incomingDeepLink {
                incomingDeepLink = nil
                handleIncomingURL(url)
            }
            await healthManager.requestAllAuthorization()
            syncAllDerivedState(reloadWidget: true)
            await stretchNotifications.rescheduleIfNeeded()
        }
    }

    private var floatingBottomDock: some View {
        let tabs = AppTab.allCases

        return HStack(spacing: 10) {
            GeometryReader { geo in
                let inset: CGFloat = 5
                let innerWidth = max(1, geo.size.width - inset * 2)
                let tabWidth = innerWidth / CGFloat(tabs.count)
                let activeIndex = tabs.firstIndex(of: selection) ?? 0
                let baseOffset = CGFloat(activeIndex) * tabWidth
                let maxOffset = CGFloat(tabs.count - 1) * tabWidth
                let thumbOffset = min(max(baseOffset + dragTranslation, 0), maxOffset)

                let previewIndex: Int = {
                    guard isDraggingDock else { return activeIndex }
                    let idx = Int((thumbOffset / tabWidth).rounded())
                    return min(max(idx, 0), tabs.count - 1)
                }()

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            RitmTheme.accent.opacity(isDraggingDock ? 0.34 : 0.22),
                                            RitmTheme.strainBlue.opacity(isDraggingDock ? 0.20 : 0.12)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.white.opacity(isDraggingDock ? 0.72 : 0.42), lineWidth: 0.9)
                        }
                        .overlay { LensHighlight() }
                        .frame(width: tabWidth, height: 48)
                        .scaleEffect(isDraggingDock ? 1.12 : 1)
                        .shadow(
                            color: Color.black.opacity(isDraggingDock ? 0.18 : 0.08),
                            radius: isDraggingDock ? 10 : 4,
                            y: 3
                        )
                        .offset(x: inset + thumbOffset)
                        .animation(.spring(response: 0.32, dampingFraction: 0.74), value: isDraggingDock)

                    HStack(spacing: 0) {
                        ForEach(Array(tabs.enumerated()), id: \.element) { idx, tab in
                            let isHighlighted = isDraggingDock ? (idx == previewIndex) : (selection == tab)
                            Button {
                                Haptics.selectionChanged()
                                visitedTabs.insert(tab)
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                    selection = tab
                                    dragTranslation = 0
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 16, weight: isHighlighted ? .semibold : .regular))
                                    Text(tab.rawValue)
                                        .font(.ritm(10, isHighlighted ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isHighlighted ? RitmTheme.accent : RitmTheme.textSecondary)
                                .frame(width: tabWidth, height: 54)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, inset)
                    .frame(width: geo.size.width, height: 58)
                    .liquidLens(
                        x: inset + thumbOffset,
                        y: 5,
                        width: tabWidth,
                        height: 48,
                        lift: isDraggingDock ? 1 : 0
                    )
                    .animation(.spring(response: 0.32, dampingFraction: 0.74), value: isDraggingDock)
                }
                .frame(height: 58)
                .glassSurface(cornerRadius: 29, interactive: true, material: true)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12, coordinateSpace: .local)
                        .onChanged { value in
                            if !isDraggingDock {
                                isDraggingDock = true
                            }
                            let clamped = min(max(baseOffset + value.translation.width, 0), maxOffset)
                            dragTranslation = clamped - baseOffset
                        }
                        .onEnded { value in
                            let threshold = tabWidth * 0.32
                            let projectedX = baseOffset + value.translation.width + value.predictedEndTranslation.width * 0.14
                            let targetIndex: Int

                            if abs(value.translation.width) < threshold && abs(value.predictedEndTranslation.width) < tabWidth * 0.45 {
                                targetIndex = activeIndex
                            } else {
                                targetIndex = min(max(Int((projectedX / tabWidth).rounded()), 0), tabs.count - 1)
                            }

                            let targetTab = tabs[targetIndex]
                            if targetTab != selection {
                                Haptics.selectionChanged()
                                visitedTabs.insert(targetTab)
                            }

                            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                selection = targetTab
                                dragTranslation = 0
                                isDraggingDock = false
                            }
                        }
                )
            }
            .frame(height: 58)

            Button {
                Haptics.soft()
                showCoachSheet = true
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(RitmTheme.accent)
                    .frame(width: 58, height: 58)
                    .glassSurface(cornerRadius: 29, tint: RitmTheme.accent, interactive: true, material: true)
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .contextMenu {
                Button {
                    showQuickActionSheet = true
                } label: {
                    Label("Быстрая запись в журнал", systemImage: "plus")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }
}

// MARK: - 1. Главная

struct HomeDashboardView: View {
    @ObservedObject var healthManager: HealthKitManager
    @ObservedObject var aiService: AIService
    @ObservedObject var journalStore: JournalStore
    @ObservedObject var streakManager: WorkoutStreakManager
    var onOpenCoach: (String) -> Void
    var onOpenSettings: () -> Void
    var onDataRefreshed: () -> Void = {}

    private static let todayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM yyyy 'г.'"
        return f
    }()

    @AppStorage("profile.name") private var userName = "Герман"
    @AppStorage("sleep.targetHours") private var targetSleepHours: Double = 8.0
    @AppStorage("sleep.wakeHour") private var wakeHour: Int = 7
    @AppStorage("sleep.wakeMinute") private var wakeMinute: Int = 30
    @AppStorage("insight.text") private var cachedInsight = ""
    @AppStorage("insight.time") private var cachedInsightTime = 0.0
    @State private var isLoadingInsight = false
    @State private var selectedMetric: HealthMetricItem? = nil
    @State private var showSleepDetail = false
    @State private var showSharePreview = false

    private var recoveryValue: Int? { healthManager.scores.recovery }
    private var strainValue: Double? { healthManager.scores.strain }
    private var sleepScoreValue: Int? { healthManager.scores.sleepScore }
    private var sleepHoursValue: Double { healthManager.scores.sleepHours ?? healthManager.sleepNight.asleepHours }
    private var deepSleepHoursValue: Double { healthManager.scores.deepSleepHours ?? healthManager.sleepNight.deepHours }

    private var recoveryColor: Color {
        RitmTheme.recoveryColor(for: recoveryValue)
    }

    private var initials: String {
        let parts = userName.trimmed.split(separator: " ")
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        return String(userName.trimmed.prefix(2)).uppercased()
    }

    private var formattedTodayDate: String {
        Self.todayFormatter.string(from: Date())
    }

    private var avg7dSleepHours: Double? {
        let valid = healthManager.sleepNights.suffix(7).filter { !$0.isEmpty }
        guard !valid.isEmpty else { return nil }
        return valid.map(\.asleepHours).reduce(0, +) / Double(valid.count)
    }

    private var avg7dSteps: Double? {
        guard let item = healthManager.metrics.first(where: { $0.id == "steps" }) else { return nil }
        let slice = item.history30Days.suffix(7).map(\.value)
        guard !slice.isEmpty else { return nil }
        return slice.reduce(0, +) / Double(slice.count)
    }

    private var sleepDebt: SleepDebtSnapshot {
        SleepDebtEngine.calculate(
            nights: healthManager.sleepNights,
            todayStrain: strainValue,
            targetHours: targetSleepHours,
            wakeUpHour: wakeHour,
            wakeUpMinute: wakeMinute
        )
    }

    private var bevelStress: BevelStressSnapshot {
        let manualStress = journalStore.currentEntry.numericValues["stress"]
        return StressScoreEngine.calculate(
            hrvLatest: healthManager.scores.hrvLatest,
            hrvBaseline: healthManager.scores.hrvBaseline,
            rhrLatest: healthManager.scores.rhrLatest,
            rhrBaseline: healthManager.scores.rhrBaseline,
            recovery: recoveryValue,
            sleepDebtHours: sleepDebt.accumulatedDebtHours,
            cardioLoad: healthManager.scores.cardioLoad,
            journalStressScale: manualStress
        )
    }

    private var dailyGoal: DailyMiniGoal {
        DailyGoalEngine.buildGoal(
            recovery: recoveryValue,
            stress: bevelStress,
            sleepDebt: sleepDebt,
            stepsToday: healthManager.scores.stepsToday,
            streakSnapshot: streakManager.snapshot
        )
    }

    private var momentHighlight: PersonalMomentHighlight {
        PersonalMomentEngine.highlight(
            sleepNight: healthManager.sleepNight,
            sleepNights: healthManager.sleepNights,
            stepsToday: healthManager.scores.stepsToday,
            avg7dSteps: avg7dSteps,
            streakSnapshot: streakManager.snapshot,
            stress: bevelStress,
            recovery: recoveryValue
        )
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                topBar.staggeredAppear(0)
                streakCard.staggeredAppear(1)
                momentAndRhythmCard.staggeredAppear(2)
                dailyGoalCard.staggeredAppear(3)
                ringsCard.staggeredAppear(4)
                stressScoreCard.staggeredAppear(5)
                weeklyComparisonStrip.staggeredAppear(6)
                aiBriefingCard.staggeredAppear(7)
                healthMonitorSection.staggeredAppear(8)
                sleepBreakdownCard.staggeredAppear(9)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .sheet(item: $selectedMetric) { metric in
            MetricDetailSheet(
                metric: metric,
                onAskAI: { prompt in
                    selectedMetric = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        onOpenCoach(prompt)
                    }
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSharePreview) {
            ShareSummarySheet(
                userName: userName,
                dateText: formattedTodayDate,
                recovery: recoveryValue,
                strain: strainValue,
                sleepScore: sleepScoreValue,
                sleepHours: healthManager.sleepNight.isEmpty ? nil : sleepHoursValue,
                deepSleepHours: healthManager.sleepNight.isEmpty ? nil : deepSleepHoursValue,
                hrvLatest: healthManager.scores.hrvLatest,
                rhrLatest: healthManager.scores.rhrLatest,
                stepsToday: healthManager.scores.stepsToday,
                caloriesToday: healthManager.scores.activeCaloriesToday,
                advice: healthManager.scores.todayTrainingAdvice
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .onAppear {
            Task { await refreshInsight(maxAge: 3 * 3600) }
        }
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Сегодня")
                    .font(.ritm(28, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)
                Text(formattedTodayDate)
                    .font(.ritm(13, .medium))
                    .foregroundStyle(RitmTheme.textSecondary)
            }
            Spacer()
            HStack(spacing: 10) {
                Button {
                    Haptics.light()
                    showSharePreview = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(RitmTheme.textPrimary)
                        .frame(width: 42, height: 42)
                        .glassSurface(cornerRadius: 21, interactive: true, material: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.pressable)

                GlassIconButton(
                    systemName: "arrow.clockwise",
                    isSpinning: healthManager.isLoading || isLoadingInsight
                ) {
                    Task {
                        await healthManager.requestAllAuthorization()
                        onDataRefreshed()
                        await refreshInsight(maxAge: 0)
                    }
                }

                Button {
                    Haptics.light()
                    onOpenSettings()
                } label: {
                    Text(initials.isEmpty ? "Я" : initials)
                        .font(.ritm(14, .bold))
                        .foregroundStyle(RitmTheme.textPrimary)
                        .frame(width: 42, height: 42)
                        .glassSurface(cornerRadius: 21, tint: RitmTheme.accent, interactive: true, material: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.pressable)
            }
        }
    }

    private var streakCard: some View {
        let s = streakManager.snapshot
        let flameColor: Color = s.isTodayRestDay ? RitmTheme.strainBlue : (s.isTodayCompleted ? .orange : RitmTheme.textSecondary)

        return LiquidGlassCard(tint: flameColor, padding: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(flameColor.opacity(0.16))
                        .frame(width: 44, height: 44)
                    Image(systemName: s.isTodayRestDay ? "snowflake" : "flame.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(flameColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("\(s.currentStreak) дн. подряд")
                            .font(.ritm(17, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.textPrimary)
                        Text("· \(s.milestone.title)")
                            .font(.ritm(12, .bold))
                            .foregroundStyle(flameColor)
                    }

                    if let rem = s.milestone.daysRemaining, let target = s.milestone.nextTargetDays {
                        Text("До вехи \(target) дн.: \(rem) дн." + (s.longestStreak > 0 ? " · рекорд \(s.longestStreak)" : ""))
                            .font(.ritm(11, .medium))
                            .foregroundStyle(RitmTheme.textTertiary)
                    }

                    if let autoReason = s.autoProtectedReason {
                        Text(autoReason)
                            .font(.ritm(12, .medium))
                            .foregroundStyle(RitmTheme.strainBlue)
                    } else if s.isTodayCompleted {
                        Text("Тренировка засчитана · огонёк горит")
                            .font(.ritm(12, .medium))
                            .foregroundStyle(RitmTheme.recoveryGreen)
                    } else if s.isTodayRestDay {
                        Text("Выходной день · серия заморожена")
                            .font(.ritm(12, .medium))
                            .foregroundStyle(RitmTheme.strainBlue)
                    } else {
                        Text("Тренировка или выходной (\(s.remainingRestDays)/\(s.weeklyRestLimit) на неделе)")
                            .font(.ritm(12))
                            .foregroundStyle(RitmTheme.textSecondary)
                            .lineLimit(2)
                    }
                }

                Spacer()

                if !s.isTodayCompleted {
                    Button {
                        Haptics.light()
                        streakManager.toggleTodayRestDay(
                            workouts: healthManager.workouts,
                            recovery: healthManager.scores.recovery
                        )
                        onDataRefreshed()
                    } label: {
                        Text(s.isTodayRestDay ? "Отменить" : "Выходной")
                            .font(.ritm(12, .bold))
                            .foregroundStyle(s.isTodayRestDay ? RitmTheme.textPrimary : .black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(s.isTodayRestDay ? RitmTheme.subtleFill : RitmTheme.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .disabled(!s.isTodayRestDay && s.remainingRestDays == 0)
                }
            }
        }
    }

    private var momentAndRhythmCard: some View {
        let item = momentHighlight
        return LiquidGlassCard(tint: item.tint, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: item.icon)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(item.tint)
                    Text(item.badge)
                        .font(.ritm(10, .bold))
                        .foregroundStyle(item.tint)
                    Spacer()
                }

                Text(item.title)
                    .font(.ritm(15, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)

                Text(item.detail)
                    .font(.ritm(12))
                    .foregroundStyle(RitmTheme.textSecondary)

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "quote.opening")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(item.tint)
                        .padding(.top, 2)
                    Text(item.rhythmReaction)
                        .font(.ritm(12, .medium))
                        .foregroundStyle(RitmTheme.textPrimary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RitmTheme.subtleFill)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private var dailyGoalCard: some View {
        let goal = dailyGoal
        return LiquidGlassCard(tint: goal.tint, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: goal.icon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(goal.tint)
                        .frame(width: 32, height: 32)
                        .background(goal.tint.opacity(0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("МИНИ-ЦЕЛЬ ДНЯ")
                            .font(.ritm(10, .bold))
                            .foregroundStyle(goal.tint)
                        Text(goal.title)
                            .font(.ritm(14, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                    }

                    Spacer()

                    Text(goal.progressLabel)
                        .font(.ritm(12, .bold).monospacedDigit())
                        .foregroundStyle(goal.tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(goal.tint.opacity(0.14))
                        .clipShape(Capsule())
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(RitmTheme.subtleFill)
                            .frame(height: 6)
                        Capsule()
                            .fill(goal.tint)
                            .frame(width: max(8, geo.size.width * min(1.0, max(0.0, goal.progress))), height: 6)
                    }
                }
                .frame(height: 6)

                Text(goal.subtitle)
                    .font(.ritm(12))
                    .foregroundStyle(RitmTheme.textSecondary)
            }
        }
    }

    private var ringsCard: some View {
        LiquidGlassCard(tint: recoveryColor) {
            HStack(spacing: 8) {
                ProgressRing(
                    title: "Нагрузка",
                    valueText: strainValue.map { String(format: "%.1f", $0) } ?? "—",
                    subtitle: "из 21",
                    progress: strainValue.map { $0 / 21.0 },
                    color: RitmTheme.strainBlue
                )
                ProgressRing(
                    title: "Восстановление",
                    valueText: recoveryValue.map { "\($0)%" } ?? "—",
                    subtitle: "Готовность",
                    progress: recoveryValue.map { Double($0) / 100.0 },
                    color: recoveryColor
                )
                ProgressRing(
                    title: "Сон",
                    valueText: sleepScoreValue.map { "\($0)%" } ?? (healthManager.sleepNight.isEmpty ? "—" : String(format: "%.1f ч", sleepHoursValue)),
                    subtitle: healthManager.sleepNight.isEmpty ? "Нет данных" : String(format: "%.1f ч", sleepHoursValue),
                    progress: sleepScoreValue.map { Double($0) / 100.0 } ?? (healthManager.sleepNight.isEmpty ? nil : min(1.0, sleepHoursValue / 8.0)),
                    color: RitmTheme.sleepIndigo
                )
            }
        }
    }

    private var stressScoreCard: some View {
        let st = bevelStress
        return Button {
            Haptics.soft()
            onOpenCoach("Мой индекс стресса сегодня \(st.score)/100 (\(st.zone.title)). \(st.primaryDriver). Как мне лучше сбалансировать день и восстановление?")
        } label: {
            LiquidGlassCard(tint: st.zone.color, padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Уровень стресса", systemImage: "waveform.path.ecg")
                            .font(.ritm(15, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                        Spacer()
                        Text("\(st.score)/100 · \(st.zone.title)")
                            .font(.ritm(12, .bold).monospacedDigit())
                            .foregroundStyle(st.zone.color)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(st.zone.color.opacity(0.16))
                            .clipShape(Capsule())
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            LinearGradient(
                                colors: [
                                    RitmTheme.recoveryGreen,
                                    RitmTheme.strainBlue,
                                    RitmTheme.recoveryYellow,
                                    RitmTheme.recoveryRed
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .opacity(0.32)
                            .clipShape(Capsule())
                            .frame(height: 8)

                            Circle()
                                .fill(st.zone.color)
                                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                                .frame(width: 14, height: 14)
                                .offset(x: max(0, min(geo.size.width - 14, geo.size.width * (Double(st.score) / 100.0) - 7)))
                        }
                    }
                    .frame(height: 14)

                    Text(st.primaryDriver)
                        .font(.ritm(12, .semibold))
                        .foregroundStyle(RitmTheme.textPrimary)

                    Text(st.recommendation)
                        .font(.ritm(12))
                        .foregroundStyle(RitmTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.pressable)
    }

    private var weeklyComparisonStrip: some View {
        let sleepDeltaText: String = {
            guard !healthManager.sleepNight.isEmpty, let avg = avg7dSleepHours, avg > 0 else { return "—" }
            let diff = sleepHoursValue - avg
            return String(format: "%@%.1f ч к ср. 7д", diff >= 0 ? "+" : "", diff)
        }()

        let stepsDeltaText: String = {
            guard let todaySteps = healthManager.scores.stepsToday, let avg = avg7dSteps, avg > 0 else { return "—" }
            let pct = Int((((Double(todaySteps) - avg) / avg) * 100).rounded())
            return "\(pct >= 0 ? "+" : "")\(pct)% к ср. 7д"
        }()

        let loadRatioText: String = {
            let base = healthManager.scores.cardioLoad.chronicLoad42d
            let acute = healthManager.scores.cardioLoad.acuteLoad7d
            guard base > 1 else { return "—" }
            let pct = Int((((acute - base) / base) * 100).rounded())
            return "Нагр. \(pct >= 0 ? "+" : "")\(pct)% к базе"
        }()

        return LiquidGlassCard(padding: 12) {
            HStack(spacing: 8) {
                comparisonBadge(icon: "bed.double.fill", text: sleepDeltaText, tint: RitmTheme.sleepIndigo)
                comparisonBadge(icon: "shoeprints.fill", text: stepsDeltaText, tint: RitmTheme.recoveryGreen)
                comparisonBadge(icon: "bolt.heart.fill", text: loadRatioText, tint: RitmTheme.strainBlue)
            }
        }
    }

    private func comparisonBadge(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
            Text(text)
                .font(.ritm(11, .semibold).monospacedDigit())
                .foregroundStyle(RitmTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(RitmTheme.subtleFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var aiBriefingCard: some View {
        let recText = recoveryValue.map { "\($0)%" } ?? "нет данных"
        let isHigh = (recoveryValue ?? 0) >= 67

        return Button {
            Haptics.soft()
            onOpenCoach("Проанализируй моё утреннее восстановление (\(recText)), стресс (\(bevelStress.score)/100), сон и дай точный план на сегодня.")
        } label: {
            LiquidGlassCard(tint: recoveryColor) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(
                            isHigh ? "Ваше восстановление на высоте" : "Умеренное восстановление",
                            systemImage: "sparkles"
                        )
                        .font(.ritm(15, .bold))
                        .foregroundStyle(RitmTheme.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(RitmTheme.textTertiary)
                    }

                    if isLoadingInsight && cachedInsight.isEmpty {
                        SkeletonLine()
                        SkeletonLine(width: 210)
                    } else {
                        Text(cachedInsight.isEmpty ? fallbackBriefing : cachedInsight)
                            .font(.ritm(14))
                            .foregroundStyle(RitmTheme.textSecondary)
                            .lineSpacing(3)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.pressable)
    }

    private var fallbackBriefing: String {
        if healthManager.sleepNight.isEmpty && recoveryValue == nil {
            return "Наденьте часы на ночь и день, чтобы программа собрала сон, пульс и реальную нагрузку."
        }
        return "Сон составил \(String(format: "%.1f", sleepHoursValue)) ч (глубокий \(String(format: "%.1f", deepSleepHoursValue)) ч), восстановление \(recoveryValue.map { "\($0)%" } ?? "—"), стресс \(bevelStress.score)/100. Нажмите для разбора от AI-коуча."
    }

    private var healthMonitorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Монитор здоровья")
                    .font(.ritm(19, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)
                Spacer()
                let inRangeCount = healthManager.monitorMetrics.filter { $0.isWithinNormalRange == true }.count
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(RitmTheme.recoveryGreen)
                    Text("\(inRangeCount)/\(healthManager.monitorMetrics.count) в норме")
                        .font(.ritm(12, .semibold).monospacedDigit())
                        .foregroundStyle(RitmTheme.recoveryGreen)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RitmTheme.recoveryGreen.opacity(0.14))
                .clipShape(Capsule())
            }

            LazyVStack(spacing: 12) {
                ForEach(healthManager.monitorMetrics) { metric in
                    Button {
                        Haptics.light()
                        selectedMetric = metric
                    } label: {
                        LiquidGlassCard(padding: 14) {
                            HStack(spacing: 12) {
                                Image(systemName: metric.icon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(metricTint(metric))
                                    .frame(width: 34, height: 34)
                                    .background(metricTint(metric).opacity(0.14))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(metric.title)
                                        .font(.ritm(15, .semibold))
                                        .foregroundStyle(RitmTheme.textPrimary)
                                    Text(metric.statusText)
                                        .font(.ritm(12, .medium))
                                        .foregroundStyle(metricTint(metric))
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(metric.formattedValueOnly)
                                        .font(.ritm(18, .bold).monospacedDigit())
                                        .foregroundStyle(RitmTheme.textPrimary)
                                    Text(metric.unitString)
                                        .font(.ritm(11, .medium))
                                        .foregroundStyle(RitmTheme.textSecondary)
                                }

                                RangeIndicatorPill(
                                    value: metric.latestValue,
                                    minVal: metric.baselineMin,
                                    maxVal: metric.baselineMax,
                                    color: metricTint(metric)
                                )
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    private var sleepBreakdownCard: some View {
        let night = healthManager.sleepNight
        let debt = sleepDebt
        let debtTint: Color = debt.accumulatedDebtHours >= 2.5 ? RitmTheme.recoveryYellow : RitmTheme.sleepIndigo

        return Button {
            Haptics.light()
            showSleepDetail = true
        } label: {
            LiquidGlassCard(tint: RitmTheme.sleepIndigo) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Фазы сна и долг сна", systemImage: "moon.stars.fill")
                            .font(.ritm(16, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                        Spacer()
                        Text(night.isEmpty ? "—" : String(format: "%.1f ч", night.asleepHours))
                            .font(.ritm(16, .bold).monospacedDigit())
                            .foregroundStyle(RitmTheme.sleepIndigo)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(RitmTheme.textTertiary)
                    }

                    if night.isEmpty {
                        Text("Нет данных о сне. Наденьте Apple Watch на ночь или включите отслеживание сна в Apple Health.")
                            .font(.ritm(13))
                            .foregroundStyle(RitmTheme.textSecondary)
                    } else {
                        SleepStageBar(night: night)

                        HStack(spacing: 8) {
                            sleepStageBadge(stage: .deep, hours: night.deepHours)
                            sleepStageBadge(stage: .rem, hours: night.remHours)
                            sleepStageBadge(stage: .core, hours: night.coreHours)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(debt.statusTitle, systemImage: "bed.double.badge.clock.fill")
                                .font(.ritm(13, .bold))
                                .foregroundStyle(debtTint)
                            Spacer()
                            Text("Отбой: \(debt.recommendedBedtimeText)")
                                .font(.ritm(12, .bold).monospacedDigit())
                                .foregroundStyle(RitmTheme.textPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RitmTheme.subtleFill)
                                .clipShape(Capsule())
                        }
                        Text(debt.statusDetail)
                            .font(.ritm(12))
                            .foregroundStyle(RitmTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(10)
                    .background(RitmTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.pressable)
        .sheet(isPresented: $showSleepDetail) {
            SleepDetailSheet(
                night: healthManager.sleepNight,
                history: healthManager.sleepNights,
                score: sleepScoreValue ?? 0
            ) { prompt in
                showSleepDetail = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    onOpenCoach(prompt)
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private func sleepStageBadge(stage: SleepStage, hours: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(stage.color).frame(width: 7, height: 7)
                Text(stage == .rem ? "REM" : stage == .core ? "Базовый" : "Глубокий")
                    .font(.ritm(11, .medium))
                    .foregroundStyle(RitmTheme.textSecondary)
            }
            Text(SleepFormat.duration(hours))
                .font(.ritm(16, .bold).monospacedDigit())
                .foregroundStyle(RitmTheme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RitmTheme.subtleFill)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func metricTint(_ metric: HealthMetricItem) -> Color {
        guard let inRange = metric.isWithinNormalRange else { return RitmTheme.textSecondary }
        return inRange ? RitmTheme.recoveryGreen : RitmTheme.recoveryYellow
    }

    private func refreshInsight(maxAge: TimeInterval) async {
        guard !isLoadingInsight, aiService.hasKey, healthManager.isAuthorized else { return }
        let now = Date().timeIntervalSince1970
        if !cachedInsight.isEmpty && (now - cachedInsightTime) < maxAge { return }

        isLoadingInsight = true
        defer { isLoadingInsight = false }

        let context = healthManager.buildAIHealthContext(journalSummary: journalStore.buildAIJournalSummary())
        if let reply = await aiService.generateOneShotRecommendation(healthContext: context) {
            withAnimation(.easeOut(duration: 0.25)) {
                cachedInsight = reply
            }
            cachedInsightTime = now
        }
    }
}

// MARK: - Карточка итогов (Share Card)

private struct ShareSummarySheet: View {
    let userName: String
    let dateText: String
    let recovery: Int?
    let strain: Double?
    let sleepScore: Int?
    let sleepHours: Double?
    let deepSleepHours: Double?
    let hrvLatest: Double?
    let rhrLatest: Double?
    let stepsToday: Int?
    let caloriesToday: Double?
    let advice: String

    @State private var renderedImage: UIImage? = nil
    @State private var showActivitySheet = false

    private var cardView: some View {
        DailySummaryShareCard(
            userName: userName,
            dateText: dateText,
            recovery: recovery,
            strain: strain,
            sleepScore: sleepScore,
            sleepHours: sleepHours,
            deepSleepHours: deepSleepHours,
            hrvLatest: hrvLatest,
            rhrLatest: rhrLatest,
            stepsToday: stepsToday,
            caloriesToday: caloriesToday,
            advice: advice
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    cardView

                    Button {
                        Haptics.soft()
                        renderAndShare()
                    } label: {
                        HStack {
                            Image(systemName: "paperplane.fill")
                            Text("Поделиться карточкой")
                        }
                        .font(.ritm(15, .bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(RitmTheme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.pressable)
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RitmTheme.background.ignoresSafeArea()
            }
            .navigationTitle("Карточка итогов")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showActivitySheet) {
                if let image = renderedImage {
                    ActivityShareView(activityItems: [image])
                }
            }
        }
    }

    @MainActor
    private func renderAndShare() {
        let renderer = ImageRenderer(content: cardView.frame(width: 390))
        renderer.scale = 3.0
        if let uiImage = renderer.uiImage {
            renderedImage = uiImage
            showActivitySheet = true
        }
    }
}

private struct DailySummaryShareCard: View {
    let userName: String
    let dateText: String
    let recovery: Int?
    let strain: Double?
    let sleepScore: Int?
    let sleepHours: Double?
    let deepSleepHours: Double?
    let hrvLatest: Double?
    let rhrLatest: Double?
    let stepsToday: Int?
    let caloriesToday: Double?
    let advice: String

    private var recColor: Color {
        RitmTheme.recoveryColor(for: recovery)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SPORT · ИТОГИ ДНЯ")
                        .font(.ritm(11, .bold))
                        .foregroundStyle(RitmTheme.accent)
                    Text(userName.isEmpty ? "Профиль" : userName)
                        .font(.ritm(22, .bold))
                        .foregroundStyle(.white)
                }
                Spacer()
                Text(dateText)
                    .font(.ritm(12, .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }

            HStack(spacing: 10) {
                metricBox(
                    title: "Восстановление",
                    value: recovery.map { "\($0)%" } ?? "—",
                    color: recColor
                )
                metricBox(
                    title: "Нагрузка",
                    value: strain.map { String(format: "%.1f", $0) } ?? "—",
                    color: RitmTheme.strainBlue
                )
                metricBox(
                    title: "Сон",
                    value: sleepHours.map { String(format: "%.1f ч", $0) } ?? (sleepScore.map { "\($0)%" } ?? "—"),
                    color: RitmTheme.sleepIndigo
                )
            }

            HStack(spacing: 10) {
                miniStat(label: "HRV", value: hrvLatest.map { "\(Int($0.rounded())) мс" } ?? "—")
                miniStat(label: "Пульс покоя", value: rhrLatest.map { "\(Int($0.rounded())) уд/м" } ?? "—")
                miniStat(label: "Шаги", value: stepsToday.map { "\($0)" } ?? "—")
                miniStat(label: "Ккал", value: caloriesToday.map { "\(Int($0.rounded()))" } ?? "—")
            }

            if let deep = deepSleepHours, deep > 0 {
                Text("Глубокий сон: \(SleepFormat.duration(deep))")
                    .font(.ritm(12, .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }

            Text(advice)
                .font(.ritm(13))
                .foregroundStyle(.white.opacity(0.85))
                .lineSpacing(3)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(20)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.09, green: 0.11, blue: 0.16),
                    Color(red: 0.05, green: 0.06, blue: 0.09)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func metricBox(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.ritm(11, .medium))
                .foregroundStyle(.white.opacity(0.65))
            Text(value)
                .font(.ritm(22, .bold).monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func miniStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.ritm(10))
                .foregroundStyle(.white.opacity(0.55))
            Text(value)
                .font(.ritm(12, .bold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct ActivityShareView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 2. Журнал (с личными экспериментами)

struct JournalTabView: View {
    @ObservedObject var healthManager: HealthKitManager
    @ObservedObject var journalStore: JournalStore
    @ObservedObject var aiService: AIService
    var onOpenCoach: (String) -> Void

    private static let selectedDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM, EEEE"
        return f
    }()

    @State private var noteDraft: String = ""
    @State private var activeExperiment: PersonalExperiment? = nil
    @State private var showNewExperimentSheet = false

    private var formattedSelectedDate: String {
        Self.selectedDateFormatter.string(from: journalStore.selectedDate)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header
                dateSwitcher
                experimentCard
                aiInsightsBanner
                autoTagsSection
                factorsSection(title: "День", category: "День")
                factorsSection(title: "Ночь и сон", category: "Ночь")
                noteSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .onAppear {
            noteDraft = journalStore.currentEntry.note
        }
        .onChange(of: journalStore.selectedDate) { _, _ in
            noteDraft = journalStore.currentEntry.note
        }
        .sheet(isPresented: $showNewExperimentSheet) {
            NewExperimentSheet(
                onCreate: { exp in
                    activeExperiment = exp
                    showNewExperimentSheet = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Журнал")
                .font(.ritm(28, .bold))
                .foregroundStyle(RitmTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer()
            Button {
                Haptics.light()
                showNewExperimentSheet = true
            } label: {
                Label("Опыт", systemImage: "flask.fill")
                    .font(.ritm(12, .semibold))
                    .foregroundStyle(RitmTheme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .glassSurface(cornerRadius: 16, interactive: true)
            }
            .buttonStyle(.pressable)
            .fixedSize()

            Button {
                Haptics.light()
                journalStore.copyFromYesterday()
                noteDraft = journalStore.currentEntry.note
            } label: {
                Label("Как вчера", systemImage: "doc.on.doc")
                    .font(.ritm(12, .semibold))
                    .foregroundStyle(RitmTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .glassSurface(cornerRadius: 16, interactive: true)
            }
            .buttonStyle(.pressable)
            .fixedSize()
        }
    }

    private var dateSwitcher: some View {
        HStack {
            Button {
                Haptics.light()
                if let prev = Calendar.current.date(byAdding: .day, value: -1, to: journalStore.selectedDate) {
                    journalStore.selectedDate = prev
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34)
                    .glassSurface(cornerRadius: 17)
            }

            Spacer()
            Text(formattedSelectedDate.capitalized)
                .font(.ritm(15, .semibold))
                .foregroundStyle(RitmTheme.textPrimary)
            Spacer()

            Button {
                Haptics.light()
                if let next = Calendar.current.date(byAdding: .day, value: 1, to: journalStore.selectedDate),
                   next <= Date() {
                    journalStore.selectedDate = next
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34)
                    .glassSurface(cornerRadius: 17)
            }
        }
        .foregroundStyle(RitmTheme.textPrimary)
    }

    private var experimentCard: some View {
        LiquidGlassCard(tint: RitmTheme.accent) {
            if let exp = activeExperiment {
                let eval = journalStore.evaluateExperiment(exp)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Эксперимент: \(exp.title)", systemImage: "flask.fill")
                            .font(.ritm(14, .bold))
                            .foregroundStyle(RitmTheme.accent)
                        Spacer()
                        Button("Завершить") {
                            activeExperiment = nil
                        }
                        .font(.ritm(12, .semibold))
                        .foregroundStyle(RitmTheme.textSecondary)
                    }

                    Text(exp.hypothesis)
                        .font(.ritm(12))
                        .foregroundStyle(RitmTheme.textSecondary)

                    Text("\(eval.statusTitle) · \(eval.deltaPercent >= 0 ? "+" : "")\(eval.deltaPercent) п.п.")
                        .font(.ritm(14, .bold).monospacedDigit())
                        .foregroundStyle(eval.deltaPercent >= 0 ? RitmTheme.recoveryGreen : RitmTheme.recoveryYellow)

                    Text(eval.detail)
                        .font(.ritm(13))
                        .foregroundStyle(RitmTheme.textPrimary)

                    Text("Дней по условию: \(eval.activeDaysCount) · Без условия: \(eval.controlDaysCount)")
                        .font(.ritm(11))
                        .foregroundStyle(RitmTheme.textTertiary)
                }
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Личный эксперимент на себе")
                            .font(.ritm(14, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                        Text("Проверьте гипотезу — например, как отказ от кофеина после 15:00 влияет на восстановление.")
                            .font(.ritm(12))
                            .foregroundStyle(RitmTheme.textSecondary)
                    }
                    Spacer()
                    Button("Запустить") {
                        showNewExperimentSheet = true
                    }
                    .font(.ritm(12, .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RitmTheme.accent)
                    .clipShape(Capsule())
                }
            }
        }
    }

    private var aiInsightsBanner: some View {
        let impacts = journalStore.calculateImpacts()
        return LiquidGlassCard(tint: RitmTheme.sleepIndigo) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Влияние привычек на восстановление", systemImage: "chart.bar.xaxis")
                        .font(.ritm(14, .bold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Spacer()
                    Button("AI-анализ") {
                        onOpenCoach("Проанализируй мои записи в дневнике за неделю и скажи, какие привычки сильнее всего влияют на моё восстановление и сон.")
                    }
                    .font(.ritm(12, .bold))
                    .foregroundStyle(RitmTheme.accent)
                }

                if impacts.isEmpty {
                    Text("Отмечайте привычки 2–3 дня подряд, чтобы алгоритм рассчитал, что повышает или снижает ваше утреннее восстановление.")
                        .font(.ritm(13))
                        .foregroundStyle(RitmTheme.textSecondary)
                } else {
                    ForEach(impacts.prefix(3)) { item in
                        HStack {
                            Image(systemName: item.icon)
                                .foregroundStyle(item.recoveryDelta >= 0 ? RitmTheme.recoveryGreen : RitmTheme.recoveryRed)
                            Text(item.factorTitle)
                                .font(.ritm(14, .medium))
                                .foregroundStyle(RitmTheme.textPrimary)
                            Spacer()
                            Text("\(item.recoveryDelta >= 0 ? "+" : "")\(item.recoveryDelta)%")
                                .font(.ritm(14, .bold).monospacedDigit())
                                .foregroundStyle(item.recoveryDelta >= 0 ? RitmTheme.recoveryGreen : RitmTheme.recoveryRed)
                        }
                    }
                }
            }
        }
    }

    private var autoTagsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Автоматически из Apple Health")
                .font(.ritm(15, .bold))
                .foregroundStyle(RitmTheme.textSecondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(healthManager.autoTags) { tag in
                    LiquidGlassCard(tint: tag.isActive ? RitmTheme.recoveryGreen : nil, padding: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: tag.icon)
                                    .foregroundStyle(tag.isActive ? RitmTheme.recoveryGreen : RitmTheme.textTertiary)
                                Spacer()
                                Text(tag.detail)
                                    .font(.ritm(11, .semibold))
                                    .foregroundStyle(RitmTheme.textSecondary)
                            }
                            Text(tag.title)
                                .font(.ritm(13, .semibold))
                                .foregroundStyle(RitmTheme.textPrimary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private func factorsSection(title: String, category: String) -> some View {
        let items = JournalStore.factors.filter { $0.category == category }
        let entry = journalStore.currentEntry

        return VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.ritm(16, .bold))
                .foregroundStyle(RitmTheme.textPrimary)

            LiquidGlassCard(padding: 12) {
                VStack(spacing: 12) {
                    ForEach(items) { factor in
                        HStack(spacing: 12) {
                            Image(systemName: factor.icon)
                                .foregroundStyle(RitmTheme.accent)
                                .frame(width: 24)
                            Text(factor.title)
                                .font(.ritm(14, .medium))
                                .foregroundStyle(RitmTheme.textPrimary)
                            Spacer()

                            if factor.inputType == .toggle {
                                let isOn = entry.toggleValues[factor.id] ?? false
                                Toggle("", isOn: Binding(
                                    get: { isOn },
                                    set: { val in
                                        Haptics.light()
                                        journalStore.setToggle(factor.id, value: val)
                                    }
                                ))
                                .labelsHidden()
                                .tint(RitmTheme.accent)
                            } else {
                                let current = Int(entry.numericValues[factor.id] ?? 0)
                                HStack(spacing: 10) {
                                    Button {
                                        Haptics.light()
                                        journalStore.setNumeric(factor.id, value: Double(max(0, current - 1)))
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .font(.system(size: 20))
                                            .foregroundStyle(RitmTheme.textSecondary)
                                    }
                                    Text("\(current)")
                                        .font(.ritm(15, .bold).monospacedDigit())
                                        .foregroundStyle(RitmTheme.textPrimary)
                                        .frame(minWidth: 18)
                                    Button {
                                        Haptics.light()
                                        let maxVal = factor.inputType == .scale ? 5 : 10
                                        journalStore.setNumeric(factor.id, value: Double(min(maxVal, current + 1)))
                                    } label: {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.system(size: 20))
                                            .foregroundStyle(RitmTheme.accent)
                                    }
                                }
                            }
                        }
                        if factor.id != items.last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Заметка дня")
                .font(.ritm(16, .bold))
                .foregroundStyle(RitmTheme.textPrimary)
            LiquidGlassCard(padding: 12) {
                TextField("Самочувствие, энергия, мысли...", text: $noteDraft, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.ritm(14))
                    .foregroundStyle(RitmTheme.textPrimary)
                    .onChange(of: noteDraft) { _, newValue in
                        journalStore.setNote(newValue)
                    }
            }
        }
    }
}

private struct NewExperimentSheet: View {
    var onCreate: (PersonalExperiment) -> Void

    @State private var title = "Без кофеина после 15:00"
    @State private var hypothesis = "Утреннее восстановление и глубокий сон вырастут"
    @State private var selectedFactorId = "caffeine"
    @State private var targetBehavior = false
    @State private var durationDays = 7

    var body: some View {
        NavigationStack {
            Form {
                Section("Название и гипотеза") {
                    TextField("Название", text: $title)
                    TextField("Гипотеза", text: $hypothesis)
                }

                Section("Фактор и правило") {
                    Picker("Фактор из журнала", selection: $selectedFactorId) {
                        ForEach(JournalStore.factors) { f in
                            Text(f.title).tag(f.id)
                        }
                    }
                    Toggle(targetBehavior ? "Цель: отмечать фактор" : "Цель: избегать фактор", isOn: $targetBehavior)
                    Stepper("Длительность: \(durationDays) дн.", value: $durationDays, in: 3...30)
                }

                Section {
                    Button("Начать эксперимент") {
                        let exp = PersonalExperiment(
                            title: title.trimmed.isEmpty ? "Эксперимент" : title.trimmed,
                            hypothesis: hypothesis.trimmed,
                            factorId: selectedFactorId,
                            targetBehavior: targetBehavior,
                            startDate: Calendar.current.startOfDay(for: Date()),
                            durationDays: durationDays
                        )
                        onCreate(exp)
                    }
                    .font(.ritm(15, .bold))
                }
            }
            .navigationTitle("Новый эксперимент")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - 3. Фитнес

struct FitnessTabView: View {
    @ObservedObject var healthManager: HealthKitManager
    @ObservedObject var aiService: AIService
    @ObservedObject var journalStore: JournalStore
    @ObservedObject var streakManager: WorkoutStreakManager
    var onOpenCoach: (String) -> Void

    @AppStorage("sleep.targetHours") private var targetSleepHours: Double = 8.0
    @State private var selectedGoal = "Выносливость и жиросжигание"
    @State private var daysPerWeek = 4
    @State private var generatedPlan: [AIWorkoutPlanDay] = []
    @State private var isGeneratingPlan = false

    @State private var showCardioDetail = false
    @State private var selectedWorkout: WorkoutSummaryItem? = nil
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var foodAnalysisResult: String = ""
    @State private var isAnalyzingFood = false

    private let goals = [
        "Выносливость и жиросжигание",
        "Набор мышечной массы",
        "Восстановление и тонус",
        "Подготовка к бегу 10 км"
    ]

    private var preWorkoutCheck: PreWorkoutCheckResult {
        let debt = SleepDebtEngine.calculate(
            nights: healthManager.sleepNights,
            todayStrain: healthManager.scores.strain,
            targetHours: targetSleepHours
        )
        return PreWorkoutCheckEngine.evaluate(
            recovery: healthManager.scores.recovery,
            sleepHours: healthManager.scores.sleepHours ?? healthManager.sleepNight.asleepHours,
            sleepDebtHours: debt.accumulatedDebtHours,
            cardioLoad: healthManager.scores.cardioLoad,
            streakDays: streakManager.snapshot.currentStreak
        )
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Фитнес и Питание")
                    .font(.ritm(28, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)

                preWorkoutCard
                cardioLoadCard
                aiWorkoutPlannerCard
                aiFoodScannerCard
                workoutsHistoryCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .sheet(isPresented: $showCardioDetail) {
            CardioDetailSheet(
                load: healthManager.scores.cardioLoad,
                vo2Max: healthManager.scores.vo2MaxLatest,
                restingHR: healthManager.scores.rhrLatest,
                restingBaseline: healthManager.scores.rhrBaseline,
                workouts: healthManager.workouts
            ) { prompt in
                showCardioDetail = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    onOpenCoach(prompt)
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $selectedWorkout) { w in
            WorkoutDetailSheet(workout: w, maxHR: healthManager.scores.cardioLoad.maxHR) { prompt in
                selectedWorkout = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    onOpenCoach(prompt)
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private var preWorkoutCard: some View {
        let check = preWorkoutCheck
        return LiquidGlassCard(tint: check.level.color) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Состояние перед стартом", systemImage: "figure.run.circle.fill")
                        .font(.ritm(16, .bold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Spacer()
                    Text(check.level.badgeText)
                        .font(.ritm(11, .bold))
                        .foregroundStyle(check.level.color)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(check.level.color.opacity(0.16))
                        .clipShape(Capsule())
                }

                Text(check.headline)
                    .font(.ritm(15, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)

                Text(check.rationale)
                    .font(.ritm(13))
                    .foregroundStyle(RitmTheme.textSecondary)

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Пульсовая зона")
                            .font(.ritm(10))
                            .foregroundStyle(RitmTheme.textSecondary)
                        Text(check.recommendedZone)
                            .font(.ritm(12, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RitmTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Длительность / Разминка")
                            .font(.ritm(10))
                            .foregroundStyle(RitmTheme.textSecondary)
                        Text("\(check.recommendedDuration) · разм. \(check.warmupMinutes) мин")
                            .font(.ritm(12, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RitmTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private var cardioLoadCard: some View {
        let load = healthManager.scores.cardioLoad
        return Button {
            Haptics.light()
            showCardioDetail = true
        } label: {
            LiquidGlassCard(tint: RitmTheme.strainBlue) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Кардионагрузка")
                            .font(.ritm(17, .bold))
                            .foregroundStyle(RitmTheme.textPrimary)
                        Spacer()
                        Text(load.statusTitle)
                            .font(.ritm(12, .bold))
                            .foregroundStyle(RitmTheme.strainBlue)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RitmTheme.strainBlue.opacity(0.15))
                            .clipShape(Capsule())
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(RitmTheme.textTertiary)
                    }

                    Text(load.statusDescription)
                        .font(.ritm(13))
                        .foregroundStyle(RitmTheme.textSecondary)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Острая (7 дн)")
                                .font(.ritm(11))
                                .foregroundStyle(RitmTheme.textSecondary)
                            Text("\(Int(load.acuteLoad7d.rounded())) ед/д")
                                .font(.ritm(16, .bold).monospacedDigit())
                                .foregroundStyle(RitmTheme.textPrimary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RitmTheme.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Базовая (42 дн)")
                                .font(.ritm(11))
                                .foregroundStyle(RitmTheme.textSecondary)
                            Text("\(Int(load.chronicLoad42d.rounded())) ед/д")
                                .font(.ritm(16, .bold).monospacedDigit())
                                .foregroundStyle(RitmTheme.textPrimary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RitmTheme.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.pressable)
    }

    private var aiWorkoutPlannerCard: some View {
        LiquidGlassCard(tint: RitmTheme.accent) {
            VStack(alignment: .leading, spacing: 12) {
                Label("AI-Конструктор плана тренировок", systemImage: "sparkles")
                    .font(.ritm(16, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)

                Picker("Цель", selection: $selectedGoal) {
                    ForEach(goals, id: \.self) { g in
                        Text(g).tag(g)
                    }
                }
                .pickerStyle(.menu)
                .tint(RitmTheme.accent)

                Stepper("Тренировок в неделю: \(daysPerWeek)", value: $daysPerWeek, in: 2...6)
                    .font(.ritm(14, .medium))
                    .foregroundStyle(RitmTheme.textPrimary)

                Button {
                    Haptics.soft()
                    Task {
                        isGeneratingPlan = true
                        let ctx = healthManager.buildAIHealthContext(journalSummary: journalStore.buildAIJournalSummary())
                        generatedPlan = await aiService.generateWeeklyWorkoutPlan(goal: selectedGoal, daysPerWeek: daysPerWeek, healthContext: ctx)
                        isGeneratingPlan = false
                    }
                } label: {
                    HStack {
                        if isGeneratingPlan {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "wand.and.stars")
                            Text("Сгенерировать план под моё здоровье")
                        }
                    }
                    .font(.ritm(14, .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RitmTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.pressable)
                .disabled(isGeneratingPlan)

                if !generatedPlan.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(generatedPlan) { day in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(day.dayName)
                                        .font(.ritm(12, .bold))
                                        .foregroundStyle(RitmTheme.accent)
                                    Spacer()
                                    Text("\(day.duration) · \(day.targetZone)")
                                        .font(.ritm(11, .semibold))
                                        .foregroundStyle(RitmTheme.textSecondary)
                                }
                                Text(day.workoutTitle)
                                    .font(.ritm(15, .bold))
                                    .foregroundStyle(RitmTheme.textPrimary)
                                Text(day.description)
                                    .font(.ritm(13))
                                    .foregroundStyle(RitmTheme.textSecondary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RitmTheme.subtleFill)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
            }
        }
    }

    private var aiFoodScannerCard: some View {
        LiquidGlassCard(tint: RitmTheme.recoveryYellow) {
            VStack(alignment: .leading, spacing: 12) {
                Label("AI-Сканер еды по фото (КБЖУ и сон)", systemImage: "camera.viewfinder")
                    .font(.ritm(16, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)

                Text("Сфотографируйте блюдо из галереи — Gemini посчитает калории, БЖУ и оценит влияние на ночное восстановление.")
                    .font(.ritm(13))
                    .foregroundStyle(RitmTheme.textSecondary)

                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    HStack {
                        Image(systemName: "photo.on.rectangle.angled")
                        Text(isAnalyzingFood ? "Анализирую фото..." : "Выбрать фото блюда")
                    }
                    .font(.ritm(14, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RitmTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .onChange(of: selectedPhotoItem) { _, item in
                    guard let item else { return }
                    Task {
                        isAnalyzingFood = true
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let uiImage = UIImage(data: data),
                           let parsed = await aiService.analyzeFoodImageStructured(uiImage) {
                            foodAnalysisResult = "**\(parsed.dishName)** — \(Int(parsed.calories)) ккал (Б: \(Int(parsed.proteinG)) г · Ж: \(Int(parsed.fatG)) г · У: \(Int(parsed.carbsG)) г)\n\n\(parsed.summaryText)"
                        } else {
                            foodAnalysisResult = "Не удалось распознать блюдо. Проверьте ключ Gemini в настройках."
                        }
                        isAnalyzingFood = false
                    }
                }

                if !foodAnalysisResult.isEmpty {
                    Text(MarkdownLite.render(foodAnalysisResult))
                        .font(.ritm(14))
                        .foregroundStyle(RitmTheme.textPrimary)
                        .padding(12)
                        .background(RitmTheme.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private var workoutsHistoryCard: some View {
        LiquidGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Последние тренировки")
                    .font(.ritm(16, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)

                if healthManager.workouts.isEmpty {
                    Text("Тренировок в Apple Health пока нет.")
                        .font(.ritm(13))
                        .foregroundStyle(RitmTheme.textSecondary)
                } else {
                    ForEach(healthManager.workouts.prefix(8)) { w in
                        Button {
                            Haptics.light()
                            selectedWorkout = w
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.activityName)
                                        .font(.ritm(14, .semibold))
                                        .foregroundStyle(RitmTheme.textPrimary)
                                    Text(w.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.ritm(12))
                                        .foregroundStyle(RitmTheme.textSecondary)
                                }
                                Spacer()
                                Text("\(Int(w.durationMinutes)) мин · \(Int(w.calories)) ккал")
                                    .font(.ritm(13, .semibold).monospacedDigit())
                                    .foregroundStyle(RitmTheme.strainBlue)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(RitmTheme.textTertiary)
                            }
                        }
                        if w.id != healthManager.workouts.prefix(8).last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 4. Биология (с трекером «Самые сильные дни»)

struct BiologyTabView: View {
    @ObservedObject var healthManager: HealthKitManager
    @ObservedObject var aiService: AIService
    @ObservedObject var journalStore: JournalStore
    var onOpenCoach: (String) -> Void

    @State private var searchText = ""
    @State private var selectedMetric: HealthMetricItem? = nil
    @State private var bestDays: [BestDayRecord] = []

    private var filteredMetrics: [HealthMetricItem] {
        if searchText.isEmpty { return healthManager.metrics }
        return healthManager.metrics.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    private func recomputeBestDays() {
        bestDays = BestDaysEngine.topDays(
            sleepNights: healthManager.sleepNights,
            workouts: healthManager.workouts,
            journalStore: journalStore,
            limit: 3
        )
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Биология")
                    .font(.ritm(28, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)

                if !bestDays.isEmpty {
                    bestDaysCard
                }

                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(RitmTheme.textSecondary)
                    TextField("Поиск по показателям...", text: $searchText)
                        .font(.ritm(15))
                        .foregroundStyle(RitmTheme.textPrimary)
                }
                .padding(12)
                .glassSurface(cornerRadius: 16)

                LazyVStack(spacing: 12) {
                    ForEach(filteredMetrics) { metric in
                        Button {
                            Haptics.light()
                            selectedMetric = metric
                        } label: {
                            LiquidGlassCard(padding: 14) {
                                HStack {
                                    Image(systemName: metric.icon)
                                        .foregroundStyle(RitmTheme.accent)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(metric.title)
                                            .font(.ritm(15, .semibold))
                                            .foregroundStyle(RitmTheme.textPrimary)
                                        Text("Среднее 14 дн: \(metric.formattedAvg14d)")
                                            .font(.ritm(12))
                                            .foregroundStyle(RitmTheme.textSecondary)
                                    }
                                    Spacer()
                                    Text(metric.formattedLatest)
                                        .font(.ritm(15, .bold).monospacedDigit())
                                        .foregroundStyle(RitmTheme.textPrimary)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(RitmTheme.textTertiary)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .task(id: healthManager.lastSyncDate) {
            recomputeBestDays()
        }
        .onAppear {
            if bestDays.isEmpty {
                recomputeBestDays()
            }
        }
        .sheet(item: $selectedMetric) { metric in
            MetricDetailSheet(metric: metric) { prompt in
                selectedMetric = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    onOpenCoach(prompt)
                }
            }
        }
    }

    private var bestDaysCard: some View {
        LiquidGlassCard(tint: RitmTheme.recoveryGreen) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Самые сильные дни (30 дн.)", systemImage: "trophy.fill")
                        .font(.ritm(16, .bold))
                        .foregroundStyle(RitmTheme.textPrimary)
                    Spacer()
                    Button("Разобрать с AI") {
                        let summary = bestDays.map { "\($0.dateFormatted) (индекс \($0.compositeScore)/100): \($0.drivers.joined(separator: "; "))" }.joined(separator: "\n")
                        onOpenCoach("Вот мои 3 лучших дня за последний месяц:\n\(summary)\nОбъясни, за счёт каких привычек и режима они получились и как их повторить.")
                    }
                    .font(.ritm(12, .bold))
                    .foregroundStyle(RitmTheme.accent)
                }

                ForEach(Array(bestDays.enumerated()), id: \.element.id) { idx, day in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("#\(idx + 1) · \(day.dateFormatted)")
                                .font(.ritm(14, .bold))
                                .foregroundStyle(RitmTheme.textPrimary)
                            Spacer()
                            Text("Индекс \(day.compositeScore)/100")
                                .font(.ritm(12, .bold).monospacedDigit())
                                .foregroundStyle(RitmTheme.recoveryGreen)
                        }
                        Text(day.drivers.joined(separator: " · "))
                            .font(.ritm(12))
                            .foregroundStyle(RitmTheme.textSecondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RitmTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }
}

// MARK: - Быстрый AI-ввод в дневник

struct QuickAIEntrySheet: View {
    @ObservedObject var aiService: AIService
    @ObservedObject var journalStore: JournalStore
    @Environment(\.dismiss) private var dismiss

    @State private var freeText = ""
    @State private var isProcessing = false
    @State private var statusFeedback = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Опишите одной фразой, что произошло сегодня — AI сам отметит нужные пункты в Журнале.")
                    .font(.ritm(14))
                    .foregroundStyle(RitmTheme.textSecondary)

                TextField("Например: Выпил 2 эспрессо днём, поздно поужинал в 22:30, настроение отличное 5/5", text: $freeText, axis: .vertical)
                    .lineLimit(4...6)
                    .font(.ritm(15))
                    .padding(14)
                    .glassSurface(cornerRadius: 18)

                Button {
                    Haptics.soft()
                    Task {
                        isProcessing = true
                        if let parsed = await aiService.parseTextToJournal(freeText) {
                            journalStore.applyAIParsedFactors(
                                toggles: parsed.toggles,
                                numbers: parsed.numbers,
                                noteAppend: freeText
                            )
                            statusFeedback = parsed.summary
                            Haptics.success()
                            try? await Task.sleep(nanoseconds: 900_000_000)
                            dismiss()
                        } else {
                            statusFeedback = "Не удалось распознать. Проверьте ключ Gemini в настройках."
                        }
                        isProcessing = false
                    }
                } label: {
                    HStack {
                        if isProcessing {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "sparkles")
                            Text("Записать в дневник через AI")
                        }
                    }
                    .font(.ritm(15, .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RitmTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .disabled(freeText.trimmed.isEmpty || isProcessing)

                if !statusFeedback.isEmpty {
                    Text(statusFeedback)
                        .font(.ritm(14, .semibold))
                        .foregroundStyle(RitmTheme.recoveryGreen)
                }

                Spacer()
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                AuroraBackground(tint: RitmTheme.accent)
                    .ignoresSafeArea()
            }
            .navigationTitle("Быстрая запись")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Шторка AI-Коуча

struct AICoachSheetView: View {
    @ObservedObject var healthManager: HealthKitManager
    @ObservedObject var aiService: AIService
    @ObservedObject var journalStore: JournalStore
    @Binding var pendingPrompt: String?
    var onOpenSettings: () -> Void

    @State private var inputText: String = ""
    @FocusState private var isFocused: Bool

    private let quickPrompts = [
        "Разбери моё восстановление сегодня",
        "Какую тренировку лучше сделать?",
        "Как мои привычки влияют на сон?"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if aiService.messages.isEmpty {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 16) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(RitmTheme.accent)
                                .padding(.top, 30)

                            Text("Персональный AI-Коуч")
                                .font(.ritm(22, .bold))
                                .foregroundStyle(RitmTheme.textPrimary)

                            if !aiService.hasKey {
                                Button("Добавить API-ключ Gemini в настройках") {
                                    onOpenSettings()
                                }
                                .font(.ritm(14, .bold))
                                .foregroundStyle(RitmTheme.recoveryYellow)
                            }

                            ForEach(quickPrompts, id: \.self) { prompt in
                                Button {
                                    submit(prompt)
                                } label: {
                                    HStack {
                                        Text(prompt)
                                            .font(.ritm(14, .medium))
                                            .foregroundStyle(RitmTheme.textPrimary)
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                        Image(systemName: "arrow.up.right")
                                            .foregroundStyle(RitmTheme.accent)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                                    .glassSurface(cornerRadius: 18)
                                }
                                .buttonStyle(.pressable)
                            }
                        }
                        .padding(16)
                    }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 10) {
                                ForEach(aiService.messages) { msg in
                                    HStack(alignment: .bottom, spacing: 0) {
                                        if msg.role == .user {
                                            Spacer(minLength: 40)
                                        }
                                        if msg.text.isEmpty && aiService.isGenerating {
                                            TypingDots()
                                                .padding(14)
                                                .glassSurface(cornerRadius: 20)
                                        } else {
                                            Text(MarkdownLite.render(msg.text))
                                                .font(.ritm(15))
                                                .foregroundStyle(RitmTheme.textPrimary)
                                                .multilineTextAlignment(.leading)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .padding(14)
                                                .glassSurface(cornerRadius: 20, tint: msg.role == .user ? RitmTheme.accent : nil)
                                        }
                                        if msg.role == .model {
                                            Spacer(minLength: 24)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .id(msg.id)
                                }
                                Color.clear.frame(height: 1).id("bottom")
                            }
                            .padding(16)
                        }
                        .onChange(of: aiService.messages.last?.text) { _, _ in
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Спроси про сон, ВСР или тренировку...", text: $inputText, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($isFocused)
                        .font(.ritm(15))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .glassSurface(cornerRadius: 22)

                    Button {
                        if aiService.isGenerating {
                            aiService.stop()
                        } else {
                            submit(inputText)
                        }
                    } label: {
                        Image(systemName: aiService.isGenerating ? "stop.fill" : "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(RitmTheme.accent))
                    }
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                AuroraBackground(tint: RitmTheme.sleepIndigo)
                    .ignoresSafeArea()
            }
            .navigationTitle("AI-Коуч")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !aiService.messages.isEmpty {
                    Button("Очистить") {
                        aiService.clearHistory()
                    }
                }
            }
        }
        .onAppear {
            if let prompt = pendingPrompt, !prompt.isEmpty {
                pendingPrompt = nil
                submit(prompt)
            }
        }
    }

    private func submit(_ text: String) {
        let clean = text.trimmed
        guard !clean.isEmpty, !aiService.isGenerating else { return }
        Haptics.light()
        inputText = ""
        isFocused = false
        let ctx = healthManager.buildAIHealthContext(journalSummary: journalStore.buildAIJournalSummary())
        aiService.send(clean, healthContext: ctx)
    }
}

// MARK: - Настройки (Liquid Glass)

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

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    profileHeaderCard
                    appearanceSection
                    sleepSection
                    stretchSection
                    geminiSection
                    modelSection
                    healthProfileSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 36)
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        }
    }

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

    private var appearanceSection: some View {
        sectionCard(title: "Оформление", icon: "paintpalette.fill", tint: activeAccent) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Тема приложения", selection: $themeRaw) {
                    ForEach(AppThemeMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: themeRaw) { _, _ in Haptics.selectionChanged() }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Акцентный цвет")
                        .font(.ritm(12, .medium))
                        .foregroundStyle(RitmTheme.textSecondary)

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
        }
    }

    private var sleepSection: some View {
        sectionCard(title: "Сон и долг сна", icon: "moon.stars.fill", tint: RitmTheme.sleepIndigo) {
            VStack(spacing: 12) {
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
    }

    private var stretchSection: some View {
        sectionCard(title: "Разминка", icon: "figure.cooldown", tint: RitmTheme.recoveryGreen) {
            VStack(alignment: .leading, spacing: 12) {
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
    }

    private var geminiSection: some View {
        sectionCard(title: "Gemini API", icon: "key.fill", tint: RitmTheme.recoveryYellow) {
            VStack(alignment: .leading, spacing: 12) {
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
    }

    private var modelSection: some View {
        sectionCard(title: "Модель AI", icon: "cpu.fill", tint: RitmTheme.strainBlue) {
            VStack(spacing: 8) {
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
    }

    private var healthProfileSection: some View {
        sectionCard(title: "Данные HealthKit", icon: "heart.text.square.fill", tint: RitmTheme.recoveryRed) {
            VStack(spacing: 10) {
                profileRow("Пол", value: healthManager.profile.biologicalSex)
                Divider().overlay(RitmTheme.subtleFill)
                profileRow("Возраст", value: healthManager.profile.age.map { "\($0) лет" } ?? "—")
                Divider().overlay(RitmTheme.subtleFill)
                profileRow("Вес", value: healthManager.profile.weightKg.map { String(format: "%.1f кг", $0) } ?? "—")
                Divider().overlay(RitmTheme.subtleFill)
                profileRow("Рост", value: healthManager.profile.heightCm.map { String(format: "%.0f см", $0) } ?? "—")
            }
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

    private func sectionCard<Content: View>(
        title: String,
        icon: String,
        tint: Color,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        LiquidGlassCard(tint: tint, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Label(title, systemImage: icon)
                    .font(.ritm(15, .bold))
                    .foregroundStyle(RitmTheme.textPrimary)
                content()
            }
        }
    }
}
