import Testing
import UIKit

/// 像手指一樣操作打開的畫面：照按鈕上的字按下去、左滑、看跳出來的提示。只在 iPhone 模擬器用。
@MainActor
struct ScreenDriver {
    struct Missing: Error, CustomStringConvertible { let description: String }

    let window: UIWindow

    init(_ window: UIWindow) {
        self.window = window
        // SwiftUI 平常不產生按鈕的資訊，要先打開輔助使用。Mac 上會改到使用者自己的設定，所以不在那裡跑。
        typealias SetEnabled = @convention(c) (Bool) -> Void
        let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW)
        for name in ["_AXSApplicationAccessibilitySetEnabled", "_AXSSetAutomationEnabled"] {
            if let symbol = dlsym(library, name) { unsafeBitCast(symbol, to: SetEnabled.self)(true) }
        }
    }

    func press(_ label: String) async throws {
        if top is UIAlertController { return try await pressInAlert(label) }
        let button = try await wait(for: "button “\(label)”") {
            elements(in: top.view).last { $0.accessibilityLabel == label && $0.accessibilityTraits.contains(.button) && !$0.accessibilityTraits.contains(.notEnabled) }
        }
        if let picker = segmentedControl(around: button),
           let index = (0..<picker.numberOfSegments).first(where: { picker.titleForSegment(at: $0) == label }) {
            // 分段選單的選項：iOS 26 的 accessibilityActivate 選不了，照 UIKit 自己的方式選。
            picker.selectedSegmentIndex = index
            picker.sendActions(for: .valueChanged)
        } else if let control = actionControl(around: button) {
            // 導覽列的按鈕是 UIKit 的。
            control.sendActions(for: [.touchUpInside, .primaryActionTriggered])
        } else {
            #expect(button.accessibilityActivate(), "“\(label)” did not react")
        }
    }

    /// 走系統自己的流程，收掉提示和執行動作的先後才會跟真的按一樣。
    private func pressInAlert(_ label: String) async throws {
        guard let alert = top as? UIAlertController else { throw Missing(description: "No alert") }
        guard let action = alert.actions.first(where: { $0.title == label }) else {
            throw Missing(description: "No alert button “\(label)”: \(alert.actions.compactMap(\.title))")
        }
        let dismiss = NSSelectorFromString("_dismissWithAction:")
        try #require(alert.responds(to: dismiss))
        alert.perform(dismiss, with: action)
        // 等它真的離開畫面；不能等它被釋放，系統什麼時候放掉不一定。
        _ = try await wait(for: "the alert to close") { alert.presentingViewController == nil ? true : nil }
        // SwiftUI 下一幀才把「提示關了」寫回狀態；手指不可能比一幀更快按到後面的畫面。
        await nextFrame()
    }

    private func nextFrame() async {
        final class Frame: NSObject {
            var done: CheckedContinuation<Void, Never>?
            @objc func tick(_ link: CADisplayLink) { link.invalidate(); done?.resume(); done = nil }
        }
        let frame = Frame()
        await withCheckedContinuation { done in
            frame.done = done
            CADisplayLink(target: frame, selector: #selector(Frame.tick)).add(to: .main, forMode: .common)
        }
    }

    /// 按內容有 `text` 的那一列。
    func pressRow(_ text: String) async throws {
        let row = try await wait(for: "row “\(text)”") {
            elements(in: top.view).last { $0.accessibilityLabel?.contains(text) == true && $0.accessibilityTraits.contains(.button) }
        }
        #expect(row.accessibilityActivate(), "“\(text)” did not react")
    }

    /// 在寫著 `row` 的那一列左滑，按 `action`。iOS 26 的測試環境拿不到左滑的按鈕，只能在 iOS 27 以上用。
    func swipe(_ row: String, _ action: String) async throws {
        let found = try await wait(for: "swipe action “\(action)” on “\(row)”") { () -> UIAccessibilityCustomAction? in
            for cell in views(UICollectionView.self, in: top.view).flatMap(\.visibleCells) {
                let parts = elements(in: cell)
                guard parts.contains(where: { $0.accessibilityLabel?.contains(row) == true }) else { continue }
                if let found = parts.flatMap({ $0.accessibilityCustomActions ?? [] }).first(where: { $0.name == action }) { return found }
            }
            return nil
        }
        if let handler = found.actionHandler {
            #expect(handler(found))
        } else {
            _ = (found.target as? NSObject)?.perform(found.selector, with: found)
        }
    }

    func waitForAlert(_ title: String) async throws {
        _ = try await wait(for: "alert “\(title)”") { (top as? UIAlertController)?.title == title ? top : nil }
    }

    /// 跳出來的畫面裡有這種系統畫面（例如分享選單）。
    func waitForPresented<Controller: UIViewController>(_ type: Controller.Type) async throws {
        func contains(_ controller: UIViewController) -> Bool {
            controller is Controller || controller.children.contains(where: contains)
        }
        _ = try await wait(for: "\(Controller.self)") { contains(top) ? true : nil }
    }

    var alertField: UITextField? { (top as? UIAlertController)?.textFields?.first }

    /// 那一項念給讀螢幕的人聽的值（例如紅點）。
    func value(of label: String) -> String? {
        elements(in: top.view).last { $0.accessibilityLabel == label }?.accessibilityValue
    }

    func isShowing(_ text: String) -> Bool {
        elements(in: top.view).contains { $0.accessibilityLabel == text }
    }

    func wait<T>(for what: String, _ find: () -> T?) async throws -> T {
        for _ in 0..<100 {
            if let found = find() { return found }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Missing(description: "No \(what). On screen: \(Set(elements(in: top.view).compactMap(\.accessibilityLabel)).sorted())")
    }

    /// 導覽列的按鈕在 Mac 上是兩層，接動作的是外層那個。
    private func actionControl(around element: NSObject) -> UIControl? {
        var view = element as? UIView
        while let current = view {
            if let control = current as? UIControl, !control.allTargets.isEmpty { return control }
            view = current.superview
        }
        return nil
    }

    private func segmentedControl(around element: NSObject) -> UISegmentedControl? {
        var view = element as? UIView
        while let current = view {
            if let picker = current as? UISegmentedControl { return picker }
            view = current.superview
        }
        return nil
    }

    private var top: UIViewController {
        var top = window.rootViewController ?? UIViewController()
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    private func views<V: UIView>(_ type: V.Type, in view: UIView) -> [V] {
        (view as? V).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    private func elements(in root: NSObject) -> [NSObject] {
        var seen: Set<ObjectIdentifier> = []
        func walk(_ object: NSObject) -> [NSObject] {
            guard seen.insert(ObjectIdentifier(object)).inserted else { return [] }
            // 看不到的不算：列表會把移除的格子藏起來留著重用。
            if let view = object as? UIView, view.isHidden || view.alpha == 0 { return [] }
            let children = (object.accessibilityElements as? [NSObject] ?? []) + ((object as? UIView)?.subviews ?? [])
            return [object] + children.flatMap(walk)
        }
        return walk(root)
    }
}
