import CoreImage
import SwiftUI
import UIKit

/// 反馈入口：用户自己的 QQ 群“kun 软件反馈”（群号 724899514）。
/// 点反馈 → 解码 bundle 里二维码拿到加群链接 → QQ 已装直接打开申请入群；
/// 解不出或没装 QQ 时退回二维码页（扫码 + 复制群号）。
enum FeedbackQQ {
    static let groupName = "kun 软件反馈"
    static let groupNumber = "724899514"
    static let qrImageName = "feedback-qq-group"

    static func decodeJoinLink() -> URL? {
        guard let url = Bundle.main.url(forResource: qrImageName, withExtension: "jpg"),
              let ciImage = CIImage(contentsOf: url)
        else { return nil }
        let options: [String: Any] = [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        guard let detector = CIDetector(
            ofType: CIDetectorTypeQRCode, context: nil, options: options)
        else { return nil }
        let features = detector.features(in: ciImage).compactMap { $0 as? CIQRCodeFeature }
        guard let text = features.first?.messageString?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            let link = URL(string: text)
        else { return nil }
        return link
    }

    static var isQQInstalled: Bool {
        guard let probe = URL(string: "mqqapi://") else { return false }
        return UIApplication.shared.canOpenURL(probe)
    }

    @discardableResult
    static func tryOpenJoin() -> Bool {
        guard let link = decodeJoinLink(), isQQInstalled else { return false }
        UIApplication.shared.open(link, options: [:], completionHandler: nil)
        return true
    }
}

/// 反馈兜底页：二维码 + 群名 + 群号 + 复制。
struct FeedbackQRView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    private let joinLink = FeedbackQQ.decodeJoinLink()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let image = UIImage(named: FeedbackQQ.qrImageName) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    Text(FeedbackQQ.groupName)
                        .font(.title3)
                        .fontWeight(.semibold)
                    Text("群号：\(FeedbackQQ.groupNumber)")
                        .foregroundColor(.secondary)
                    Text("扫一扫二维码，加入群聊")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Button {
                        UIPasteboard.general.string = FeedbackQQ.groupNumber
                        copied = true
                    } label: {
                        Text(copied ? "已复制群号" : "复制群号")
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    if let link = joinLink {
                        Button {
                            UIApplication.shared.open(
                                link, options: [:], completionHandler: nil)
                        } label: {
                            Text("打开 QQ 加群")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("反馈")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
