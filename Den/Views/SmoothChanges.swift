import SwiftUI

/// 畫面上每個會變的地方（清單增刪、區塊出現消失、數字改變）都用同一種動畫，或用 instantChanges 直接換。
/// 開了「減少動態效果」改成短而緩的動畫、不彈跳，數字不滾、只淡入淡出。
/// （清單列的位置移動是系統做的，沒辦法換成純淡入淡出。）scripts/check 會檢查有清單的畫面都用到其中一種。
private struct SmoothChanges<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy, value: value)
    }
}

private struct RollingNumber: ViewModifier {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .opacity : .numericText(value: value))
            .modifier(SmoothChanges(value: value))
    }
}

/// 標籤在畫面上看得到的部分：資料庫的物件只比是不是同一筆，改名要另外比。
struct ShownTag: Equatable {
    let id: UUID
    let name: String

    init(_ tag: FocusTag) {
        id = tag.id
        name = tag.name
    }
}

extension View {
    /// `value` 一變，這個畫面裡跟著變的東西都平順地過去。
    func smoothChanges<Value: Equatable>(of value: Value) -> some View {
        modifier(SmoothChanges(value: value))
    }

    /// 這個畫面裡的東西改變時直接換過去，跟系統一樣不做動畫。
    func instantChanges() -> some View {
        transaction { $0.animation = nil }
    }

    /// 數字改變時一位一位滾過去。
    func rollingNumber(_ value: Double) -> some View {
        modifier(RollingNumber(value: value))
    }
}
