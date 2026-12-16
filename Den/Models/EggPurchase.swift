import Foundation
import SwiftData

/// Private, synced purchase intent and delivery receipt. Save before asking Apple
/// to charge; finish only after the verified transaction has been saved here.
@Model
final class EggPurchase {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var colorRaw: String = "white"
    var characterID: String = ""
    var transactionID: String = ""
    var state: String = "requested"
    var revoked: Bool = false

    init(color: EggColor, characterID: String) {
        self.colorRaw = color.rawValue
        self.characterID = characterID
    }

    /// Apple 不會通知「家長拒絕」，所以沒有下文的購買過期後要放掉角色。
    /// 過期後才到的款項仍會交付，角色被佔走就換一隻（見 EggStore.deliver）。
    static let reservationLifetime: TimeInterval = 7 * 86_400

    func reservesCharacter(at now: Date = .now) -> Bool {
        !revoked && (state == "requested" || state == "pending") && now.timeIntervalSince(createdAt) < Self.reservationLifetime
    }
    var isDelivered: Bool { state == "delivered" && !revoked }

    static func reservedIDs(in purchases: [EggPurchase], at now: Date = .now) -> Set<String> {
        Set(purchases.filter { $0.reservesCharacter(at: now) }.map(\.characterID))
    }
}
