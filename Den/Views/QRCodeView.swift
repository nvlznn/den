import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI
import VisionKit

struct LinkedID: Identifiable, Hashable {
    let id: String
}

/// 我的 QR code，下面可以開相機掃別人的。
struct QRCodeView: View {
    let me: FriendProfile
    @State private var isScanning = false
    @State private var scanned: LinkedID?

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            if let image = Self.image(for: SocialID.friendLink(profileID: me.id)) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 240)
                    .padding(20)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityLabel("QR Code")
            }
            PersonLabel(person: me)
            Spacer()
            if DataScannerViewController.isSupported {
                Button {
                    isScanning = true
                } label: {
                    Label("Scan", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding()
        .navigationTitle("QR Code")
        .navigationBarTitleDisplayMode(.inline)
        .appFullScreenCover(isPresented: $isScanning) {
            QRScannerSheet { text in
                guard let id = SocialID.profileID(fromLink: text) else { return false }
                isScanning = false
                scanned = LinkedID(id: id)
                return true
            }
        }
        .appSheet(item: $scanned) { item in
            LinkedPersonSheet(profileID: item.id)
        }
    }

    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// 掃到或用連結打開的人：顯示卡片和加好友按鈕。
struct LinkedPersonSheet: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let profileID: String
    @State private var person: FriendProfile?
    @State private var problem: LocalizedStringKey?

    var body: some View {
        NavigationStack {
            Form {
                if let person {
                    Section {
                        HStack {
                            PersonLabel(person: person)
                            Spacer()
                            FriendActionButton(person: person)
                        }
                    }
                } else if let problem {
                    Text(problem)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Add Friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                do {
                    person = try await social.person(id: profileID)
                    if person == nil { problem = "No user found" }
                } catch {
                    problem = "Unable to Load"
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// 全螢幕相機。掃到的文字交給 `onScan`，它回傳 false（不是要的 QR code）就提示一下、繼續掃。
struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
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
                    QRScanner { text in
                        if !onScan(text) { showsInvalid = true }
                    }
                    .ignoresSafeArea()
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
            .task {
                // 第一次用先問相機權限；拒絕過就顯示去設定。
                if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                }
                isAvailable = DataScannerViewController.isAvailable
            }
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
