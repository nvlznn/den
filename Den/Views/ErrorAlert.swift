import SwiftUI

extension View {
    /// 只有標題和 OK 的提示。`message` 有值就跳出，關掉後變回 nil。
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert(message.wrappedValue ?? "",
              isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") {}
        }
    }
}

extension String {
    static var couldntSave: String { String(localized: "Couldn’t Save") }
    static var couldntShare: String { String(localized: "Couldn’t Share") }
}
