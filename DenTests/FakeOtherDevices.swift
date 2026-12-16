import Foundation
@testable import Den

/// 記下這台公開給其他裝置的計時，不碰 iCloud。
@MainActor
final class FakeOtherDevices: OtherDevices {
    private(set) var published: ActiveSession?

    func publish(_ session: ActiveSession?) { published = session }
    func reload() {}
    func notice(at now: Date) -> String? { nil }
}
