import CryptoKit
import Foundation

/// 自己建的紀錄的名稱。公開資料庫的名稱先搶先贏，所以用只有自己知道的密語（`NameSecret`）算：
/// 別人算不出來，就沒辦法先佔走。同一個帳號的每台裝置算出來都一樣，所以自己的紀錄可以直接用名稱讀。
struct PrivateNames {
    private let key: SymmetricKey

    init(secret: String) {
        key = SymmetricKey(data: Data(secret.utf8))
    }

    var profile: String { name(.profile, "") }
    func edge(to profileID: String) -> String { name(.edge, profileID) }
    func entry(roomID: String) -> String { name(.roomMember, roomID) }
    /// 第 2 版以後；第 1 版見 `SocialRecord.firstConfigName`。
    func config(roomID: String, version: Int) -> String { name(.roomConfig, "\(roomID):\(version)") }
    func invite(roomID: String, to profileID: String) -> String { name(.roomInvite, "\(roomID):\(profileID)") }
    func contribution(_ sessionKey: String) -> String { "c_" + hash("contribution:\(sessionKey)") }

    private func name(_ kind: SocialRecord.Kind, _ recordKey: String) -> String {
        kind.rawValue + "_" + hash("\(kind.rawValue):\(recordKey)")
    }

    private func hash(_ text: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key).map { String(format: "%02x", $0) }.joined()
    }
}
