import SwiftUI

/// deadman2 界面基础件（自设计，不照抄旧布局）：深色底、卡片网格、
/// 文字先显示、封面后渲染（封面加载不挡标题与滑动）。
enum Theme {
    static let background = Color(red: 0.05, green: 0.05, blue: 0.07)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.14)
    static let accent = Color(red: 0.98, green: 0.35, blue: 0.45)
}

/// 封面图：占位深色，加载完淡入。aspect 是宽高比。
struct CoverImage: View {
    let urlString: String?
    var aspect: CGFloat = 3.0 / 4.0

    var body: some View {
        CachedImage(urlString: urlString, targetWidth: 360) {
            ZStack {
                Theme.card
                Image(systemName: "film")
                    .foregroundColor(.white.opacity(0.25))
            }
        }
        .aspectRatio(aspect, contentMode: .fill)
        .clipped()
    }
}

/// 海报卡：封面 + 标题 + 备注行。标题先渲染，封面后到。
struct PosterCard: View {
    let name: String
    let pic: String?
    let remark: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(urlString: pic)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(name)
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundColor(.primary)
                .lineLimit(1)
            Text(remark ?? " ")
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
    }
}

/// 网格列：竖屏 3 列自适应（横屏/iPad 自动变多）。
let posterGridColumns = [
    GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 12)
]

/// 空/错状态行。
struct StateRow: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
    }
}

/// 集数网格按钮。
struct EpisodeButton: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(selected ? Theme.accent : Theme.card)
                .foregroundColor(selected ? .white : .primary)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

let episodeGridColumns = [
    GridItem(.adaptive(minimum: 72, maximum: 120), spacing: 8)
]
