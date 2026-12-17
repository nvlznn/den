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
