import Foundation
import Testing

/// App Store 要求每個外掛的 build 號和 App 一樣，否則每次上傳都會收到 ITMS-90473。
struct AppBundleTests {
    @Test func extensionsShareTheAppBuildNumber() throws {
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        let extensions = try FileManager.default
            .contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "appex" }
        #expect(!extensions.isEmpty)
        let appBuild = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        for url in extensions {
            let bundle = try #require(Bundle(url: url))
            #expect(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == appBuild, "\(url.lastPathComponent)")
        }
    }
}
