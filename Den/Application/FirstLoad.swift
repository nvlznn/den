import Foundation

/// 清單第一次從 iCloud 抓的進度：分得出「還在抓」「抓不到」和「真的是空的」。
/// 抓到過就一直是 loaded，之後重抓失敗時畫面保留手上的清單。
enum FirstLoad: Equatable, Sendable {
    case loading
    case loaded
    case failed

    mutating func begin() {
        if self == .failed { self = .loading }
    }

    mutating func finish(succeeded: Bool) {
        if succeeded {
            self = .loaded
        } else if self == .loading {
            self = .failed
        }
    }
}
