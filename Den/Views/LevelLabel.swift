import Foundation

extension Level {
    /// 「Lv 1,234」：跟其他句子裡的等級一樣照語言加千分位。LCD 的像素字沒有逗號，不用這個。
    static func label(_ number: Int) -> String {
        "Lv \(number.formatted())"
    }
}
