import Charts
import SwiftData
import SwiftUI

/// 「Statistics」分頁：日、週、月的專注數據。上方的熱力圖選期間，下面跟著那段期間。
struct StatisticsView: View {
    @Query private var sessions: [FocusSession]
    @Query(sort: [SortDescriptor(\CharacterLibrary.createdAt), SortDescriptor(\CharacterLibrary.id)]) private var libraries: [CharacterLibrary]
    @AppStorage("characterID") private var characterID = PetSprites.defaultCharacterID

    @AppStorage(DayBoundary.key, store: DayBoundary.store) private var dayStartHour = DayBoundary.defaultHour
    @State private var range = StatsRange(period: .day, containing: DayBoundary.current.shift(.now))
    @State private var page = StatsPage(period: .day, containing: DayBoundary.current.shift(.now))

    private var boundary: DayBoundary { DayBoundary(hour: dayStartHour) }

    private var items: [FocusStats.Item] {
        let boundary = boundary
        return sessions.map {
            FocusStats.Item(
                startedAt: boundary.shift($0.startedAt),
                duration: $0.duration,
                tagName: $0.displayTagName
            )
        }
    }

    var body: some View {
        let items = items
        let now = boundary.shift(.now)
        let stats = FocusStats(items: items, range: range, now: now)

        NavigationStack {
            List {
                Section {
                    Picker("Period", selection: period) {
                        ForEach(StatsPeriod.allCases) { period in
                            Text(StatsFormat.title(period)).tag(period)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)

                Section {
                    HeatmapView(
                        page: page,
                        cells: page.cells(items: items),
                        selected: range,
                        now: now,
                        onSelect: { range = StatsRange(period: page.period, containing: $0) },
                        onShift: shiftPage
                    )
                    .padding(.vertical, 8)
                }

                Section("Overview") {
                    LabeledContent("Sessions") {
                        Text(verbatim: "\(stats.totalSessions)")
                    }
                    LabeledContent("Time") {
                        Text(DurationText.hoursAndMinutes(stats.totalDuration))
                    }
                }

                if let title = StatsFormat.summaryTitle(range.period) {
                    Section(title) {
                        VStack(spacing: 16) {
                            if range.period == .week {
                                FocusDaysView(stats: stats)
                                Divider()
                            }
                            StatsGrid(stats: stats)
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section("Focus Time") {
                    DistributionChart(stats: stats)
                }

                Section("Tags") {
                    if stats.tags.isEmpty {
                        Text("No sessions")
                            .foregroundStyle(.secondary)
                    } else {
                        BreakdownView(stats: stats)
                    }
                }
            }
            .instantChanges()
            .navigationTitle("Statistics")
            .toolbar {
                if !range.isCurrent(now: now) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Today") { select(period: range.period, containing: now) }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink {
                        RecordsView()
                    } label: {
                        Image(systemName: "book.closed")
                    }
                    .accessibilityLabel("Records")
                    ShareCardButton { shareCard(stats: stats, now: now) } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    /// 正在看的期間的分享圖片：目前選的角色（還沒孵就是蛋）。
    private func shareCard(stats: FocusStats, now: Date) -> ShareCard {
        let collection = libraries.first?.collection
        let character = PetSprites.character(id: collection?.displayID(for: characterID) ?? "egg")
        return .focus(duration: stats.totalDuration, sessions: stats.totalSessions, character: character,
                      characterName: collection?.name(for: characterID) ?? character.name,
                      range: range, isCurrent: range.isCurrent(now: now))
    }

    /// 換單位時停在包含「現在看的這段期間開頭」的那一格；看的是本期就留在今天。
    private var period: Binding<StatsPeriod> {
        Binding {
            range.period
        } set: { newPeriod in
            let now = boundary.shift(.now)
            select(period: newPeriod, containing: range.contains(now) ? now : range.interval.start)
        }
    }

    private func select(period: StatsPeriod, containing date: Date) {
        range = StatsRange(period: period, containing: date)
        page = StatsPage(period: period, containing: date)
    }

    /// 換頁後選那一頁已經過的最後一格（看的是本期就是今天、這週、這個月）。
    private func shiftPage(by count: Int) {
        page = page.shifted(by: count)
        if let start = page.latestCell(atOrBefore: boundary.shift(.now)) {
            range = StatsRange(period: page.period, containing: start)
        }
    }
}

// MARK: - Heatmap

/// 一頁的格子，顏色越深專注越久。Day 照日曆排、Week 5 欄、Month 4 欄。
private struct HeatmapView: View {
    let page: StatsPage
    let cells: [FocusStats.Bucket]
    let selected: StatsRange
    let now: Date
    let onSelect: (Date) -> Void
    let onShift: (Int) -> Void

    private var columns: Int {
        switch page.period {
        case .day: 7
        case .week: 5
        case .month: 4
        }
    }

    /// Day 的第一天前面補空格，對齊星期。
    private var slots: [FocusStats.Bucket?] {
        guard page.period == .day, let first = cells.first else { return cells }
        let calendar = Calendar.current
        let blanks = (calendar.component(.weekday, from: first.start) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: blanks) + cells
    }

    var body: some View {
        let slots = slots
        let peak = cells.map(\.duration).max() ?? 0

        VStack(spacing: 12) {
            navigator

            // 最多六列，直接排好，放在 List 裡高度才不會跳。
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                if page.period == .day {
                    GridRow {
                        ForEach(StatsFormat.weekdayInitials(), id: \.offset) { item in
                            Text(item.element)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                ForEach(0..<((slots.count + columns - 1) / columns), id: \.self) { row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < slots.count, let cell = slots[index] {
                                HeatCell(
                                    period: page.period,
                                    cell: cell,
                                    level: StatsPage.heatLevel(cell.duration, peak: peak),
                                    isSelected: selected.period == page.period && selected.interval.start == cell.start,
                                    isFuture: cell.start > now
                                ) {
                                    onSelect(cell.start)
                                }
                            } else {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                            }
                        }
                    }
                }
            }
        }
    }

    private var navigator: some View {
        HStack {
            Button {
                onShift(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("Previous")

            Spacer()

            Text(StatsFormat.pageTitle(page))
                .font(.title3.weight(.semibold))
                .monospacedDigit()

            Spacer()

            Button {
                onShift(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel("Next")
            .disabled(page.interval.end > now)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
    }
}

private struct HeatCell: View {
    let period: StatsPeriod
    let cell: FocusStats.Bucket
    let level: Int
    let isSelected: Bool
    let isFuture: Bool
    let action: () -> Void

    /// 同一個主色由淺到深分 4 級；沒專注是淺灰。
    private var fill: Color {
        switch level {
        case 0: Color(.tertiarySystemFill)
        case 1: Color.accentColor.opacity(0.25)
        case 2: Color.accentColor.opacity(0.5)
        case 3: Color.accentColor.opacity(0.75)
        default: Color.accentColor
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(StatsFormat.cellLabel(cell.start, period: period))
                    .font(period == .day ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                Text(cell.duration > 0 ? StatsFormat.shortDuration(cell.duration) : " ")
                    .font(.caption2)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(isFuture ? Color(.tertiaryLabel) : level >= 3 ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: period == .day ? 44 : 52)
            .background(isFuture ? Color.clear : fill, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if isSelected {
                    // 細的灰框：深淺格子上都看得到，又不會太搶眼。
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.45), lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel(StatsFormat.cellAccessibility(cell, period: period))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Focus Days

/// 週的七個圓圈。有專注的日子實心，下面顯示時長，今天下面有一個小點。
private struct FocusDaysView: View {
    let stats: FocusStats

    var body: some View {
        switch stats.range.period {
        case .week:
            HStack(alignment: .top, spacing: 0) {
                ForEach(stats.days) { day in
                    VStack(spacing: 6) {
                        Text(StatsFormat.weekdayInitial(day.start))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        DayMark(isFocused: day.duration > 0)
                            .frame(width: 34, height: 34)
                        DayCaption(day: day)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(StatsFormat.dayAccessibility(day))
                }
            }

        case .day, .month:
            EmptyView()
        }
    }
}

/// 圓圈下面的時長，今天再加一個小點。固定高度，沒專注的日子也佔位，格子才不會跳動。
private struct DayCaption: View {
    @AppStorage(DayBoundary.key, store: DayBoundary.store) private var dayStartHour = DayBoundary.defaultHour
    let day: FocusStats.Bucket

    var body: some View {
        VStack(spacing: 3) {
            Text(day.duration > 0 ? StatsFormat.shortDuration(day.duration) : " ")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Circle()
                .fill(Calendar.current.isDate(day.start, inSameDayAs: DayBoundary(hour: dayStartHour).shift(.now)) ? Color.accentColor : Color.clear)
                .frame(width: 5, height: 5)
        }
    }
}

/// 有專注：實心圓加勾；沒有：空心圓。
private struct DayMark: View {
    let isFocused: Bool

    var body: some View {
        if isFocused {
            Circle()
                .fill(Color.accentColor)
                .overlay {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                }
        } else {
            Circle()
                .strokeBorder(Color(.separator), lineWidth: 1.5)
        }
    }
}

private struct StatsGrid: View {
    let stats: FocusStats

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
            GridRow {
                StatCell(title: "Daily Average", value: DurationText.hoursAndMinutes(stats.dailyAverage))
                StatCell(title: "Per Active Day", value: DurationText.hoursAndMinutes(stats.perActiveDay))
            }
        }
    }
}

private struct StatCell: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Distribution

/// 單一系列的長條圖，用主色、不放圖例。點長條看數值。
private struct DistributionChart: View {
    @AppStorage(DayBoundary.key, store: DayBoundary.store) private var dayStartHour = DayBoundary.defaultHour
    let stats: FocusStats

    @State private var selectedDate: Date?

    /// 「日」用分鐘，其他用小時。
    private var usesMinutes: Bool { stats.range.period == .day }
    private var unitName: LocalizedStringResource { usesMinutes ? "Minutes" : "Hours" }
    private var unitNameLowercased: String { usesMinutes ? String(localized: "minutes") : String(localized: "hours") }

    private func value(_ bucket: FocusStats.Bucket) -> Double {
        bucket.duration / (usesMinutes ? 60 : 3600)
    }

    private var selectedBucket: FocusStats.Bucket? {
        guard let selectedDate else { return nil }
        let component = stats.range.period.bucketComponent
        return stats.buckets.first {
            Calendar.current.isDate($0.start, equalTo: selectedDate, toGranularity: component)
        }
    }

    var body: some View {
        Chart {
            ForEach(stats.buckets) { bucket in
                BarMark(
                    x: .value("Time", bucket.start, unit: stats.range.period.bucketComponent),
                    y: .value(unitName, value(bucket))
                )
                .foregroundStyle(Color.accentColor.opacity(selectedBucket == nil || selectedBucket == bucket ? 1 : 0.35))
                .cornerRadius(4)
            }

            if let selectedBucket {
                RuleMark(x: .value("Time", selectedBucket.start, unit: stats.range.period.bucketComponent))
                    .foregroundStyle(Color.clear)
                    // 限制在圖表裡：超出上緣會被上一個區塊蓋掉，日期那行就看不到。
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(spacing: 2) {
                            Text(StatsFormat.bucketTitle(selectedBucket.start, period: stats.range.period, boundary: DayBoundary(hour: dayStartHour)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(DurationText.hoursAndMinutes(selectedBucket.duration))
                                .font(.callout.weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                    }
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartXAxis { xAxis }
        .chartYAxis {
            AxisMarks(position: .trailing) { _ in
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .frame(height: 220)
        .padding(.vertical, 8)
        .accessibilityLabel(String(localized: "Focus time distribution in \(unitNameLowercased)"))
    }

    @AxisContentBuilder
    private var xAxis: some AxisContent {
        switch stats.range.period {
        case .day:
            AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                AxisGridLine()
                // 橫軸的時間是挪過的，標籤要還原成真正的幾點。
                if let date = value.as(Date.self) {
                    AxisValueLabel(StatsFormat.hourLabel(DayBoundary(hour: dayStartHour).unshift(date)))
                }
            }
        case .week:
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
            }
        case .month:
            AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day())
            }
        }
    }
}

// MARK: - Breakdown

/// 依標籤的甜甜圈圖，加上同時當圖例和表格用的明細。
private struct BreakdownView: View {
    let stats: FocusStats

    private static let tagLimit = 7

    private static var isChinese: Bool { Locale.current.language.languageCode?.identifier == "zh" }

    var body: some View {
        let shares = stats.foldedTags(limit: Self.tagLimit)

        Chart(Array(shares.enumerated()), id: \.element.id) { index, share in
            SectorMark(
                angle: .value("Duration", share.duration),
                innerRadius: .ratio(0.6),
                angularInset: 1.5
            )
            .cornerRadius(3)
            .foregroundStyle(color(index: index, share: share))
        }
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame {
                    let rect = geometry[frame]
                    VStack(spacing: 0) {
                        Text(DurationText.hoursAndMinutes(stats.totalDuration))
                            // 中文字比較寬，同樣的字級會頂到圓環，所以縮小一級。
                            .font(Self.isChinese ? .subheadline.weight(.semibold) : .headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: rect.width * 0.55)
                        Text("total")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .frame(height: 200)
        .padding(.vertical, 8)
        .accessibilityHidden(true)

        ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Circle()
                    .fill(color(index: index, share: share))
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(share.name)
                    Text("\(RecordFormat.sessions(share.count)) | \(DurationText.hoursAndMinutes(share.duration)) | \(Int((share.fraction * 100).rounded()))%")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func color(index: Int, share: FocusStats.TagShare) -> Color {
        index >= Self.tagLimit ? ChartPalette.other : ChartPalette.color(at: index)
    }
}

// MARK: - Format

enum StatsFormat {
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        if format.contains(":") {
            formatter.dateFormat = format
        } else {
            formatter.setLocalizedDateFormatFromTemplate(format)
        }
        return formatter
    }

    private static let monthYear = formatter("yMMMM")
    private static let year = formatter("y")
    private static let hourFormatter = formatter("HH:00")

    static func title(_ period: StatsPeriod) -> String {
        switch period {
        case .day: String(localized: "Day")
        case .week: String(localized: "Week")
        case .month: String(localized: "Month")
        }
    }

    /// 日檢視沒有這一區。
    static func summaryTitle(_ period: StatsPeriod) -> String? {
        switch period {
        case .day: nil
        case .week: String(localized: "Weekly Focus Days")
        case .month: String(localized: "Monthly Summary")
        }
    }

    static func rangeTitle(_ range: StatsRange) -> String {
        switch range.period {
        case .day: RecordFormat.day(range.interval.start)
        case .week: RecordFormat.weekRange(RecordWeek(containing: range.interval.start))
        case .month: monthYear.string(from: range.interval.start)
        }
    }

    /// 長條圖上被點到的那一根的名稱。
    static func bucketTitle(_ date: Date, period: StatsPeriod, boundary: DayBoundary) -> String {
        switch period {
        case .day: hourFormatter.string(from: boundary.unshift(date))
        case .week, .month: RecordFormat.day(date)
        }
    }

    /// 熱力圖一頁的標題：「2025 年 12 月」、「2025 年 10–12 月」、「2025 年」。
    static func pageTitle(_ page: StatsPage) -> String {
        switch page.period {
        case .day:
            return monthYear.string(from: page.interval.start)
        case .week:
            let formatter = DateIntervalFormatter()
            formatter.dateTemplate = "yMMM"
            return formatter.string(from: page.interval.start, to: page.interval.end.addingTimeInterval(-1))
        case .month:
            return year.string(from: page.interval.start)
        }
    }

    /// 格子上的字：日是「6」（中文也不加「日」，跟日曆一樣），週是「10/6」，月是「Oct」。
    static func cellLabel(_ date: Date, period: StatsPeriod, locale: Locale = .current) -> String {
        switch period {
        case .day: Calendar.current.component(.day, from: date).formatted(.number.locale(locale))
        case .week: date.formatted(Date.FormatStyle(locale: locale).month(.defaultDigits).day())
        case .month: date.formatted(Date.FormatStyle(locale: locale).month(.abbreviated))
        }
    }

    static func cellAccessibility(_ cell: FocusStats.Bucket, period: StatsPeriod) -> String {
        let name = switch period {
        case .day: RecordFormat.day(cell.start)
        case .week: RecordFormat.weekRange(RecordWeek(containing: cell.start))
        case .month: monthYear.string(from: cell.start)
        }
        return cell.duration > 0
            ? String(localized: "\(name), \(DurationText.hoursAndMinutes(cell.duration))")
            : String(localized: "\(name), no focus")
    }

    /// 橫軸的整點標籤，例如「4」。
    static func hourLabel(_ date: Date) -> String {
        String(Calendar.current.component(.hour, from: date))
    }

    /// 「S」「M」「T」…
    static func weekdayInitial(_ date: Date) -> String {
        let calendar = Calendar.current
        return calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
    }

    /// 依日曆的一週起始日排好的星期縮寫。
    static func weekdayInitials() -> [EnumeratedSequence<[String]>.Element] {
        let calendar = Calendar.current
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array((symbols[first...] + symbols[..<first]).enumerated())
    }

    /// 「5:25」= 5 小時 25 分。
    static func shortDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    static func dayAccessibility(_ day: FocusStats.Bucket) -> String {
        let date = RecordFormat.day(day.start)
        return day.duration > 0 ? String(localized: "\(date), \(DurationText.hoursAndMinutes(day.duration))") : String(localized: "\(date), no focus")
    }
}
