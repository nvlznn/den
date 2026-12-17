import AVFoundation
import SwiftUI
import VisionKit

/// 掃 QR code 的相機。測試換成假的，不用真的鏡頭。
@MainActor
struct QRCamera {
    /// 能不能用；第一次會先問相機權限。
    let prepare: @MainActor () async -> Bool
    /// 相機畫面，掃到的文字傳給 closure。
    let preview: @MainActor (_ onScan: @escaping (String) -> Void) -> AnyView

    static let live = QRCamera {
        // 這台裝置不支援就不用問權限。
        guard DataScannerViewController.isSupported else { return false }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        return DataScannerViewController.isAvailable
    } preview: { onScan in
        AnyView(QRScanner(onScan: onScan).ignoresSafeArea())
    }
}

/// 全螢幕相機。掃到的文字交給 `onScan`，它回傳 false（不是要的 QR code）就提示一下、繼續掃。
struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var camera = QRCamera.live
    let onScan: (String) -> Bool

    @State private var isAvailable: Bool?
    @State private var showsInvalid = false

    var body: some View {
        NavigationStack {
            Group {
                switch isAvailable {
                case nil:
                    ProgressView()
                case true?:
                    camera.preview { text in
                        if !onScan(text) { showsInvalid = true }
                    }
                case false?:
                    ContentUnavailableView {
                        Label("Camera Unavailable", systemImage: "camera")
                    } actions: {
                        Button("Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if showsInvalid {
                    Text("Not a Den QR Code")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 40)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { isAvailable = await camera.prepare() }
            .task(id: showsInvalid) {
                guard showsInvalid else { return }
                try? await Task.sleep(for: .seconds(2))
                showsInvalid = false
            }
        }
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onScan = onScan
        if !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onScan: onScan)
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScan: (String) -> Void
        /// 同一個 code 停在鏡頭前只處理一次。
        private var last: String?

        init(onScan: @escaping (String) -> Void) {
            self.onScan = onScan
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                guard case .barcode(let code) = item, let text = code.payloadStringValue, text != last else { continue }
                last = text
                onScan(text)
                return
            }
        }
    }
}
