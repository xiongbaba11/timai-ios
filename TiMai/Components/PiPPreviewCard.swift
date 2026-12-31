import SwiftUI

struct PiPPreviewCard: View {
    let style: PiPStyleConfig
    var question: String = "示例题干：计算机中 CPU 的中文全称是什么？"
    var answer: String = "答案：A. 中央处理器"

    var body: some View {
        let qSize: CGFloat = 13
        let aSize = max(12, min(28, qSize * CGFloat(style.answerToQuestionFontRatio)))

        VStack(alignment: .leading, spacing: 6) {
            Text("题脉")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(Color(hex: style.answerHex).opacity(0.85))

            Text(question)
                .font(.system(size: qSize, weight: .medium))
                .foregroundColor(Color(hex: style.questionHex))
                .lineLimit(style.questionMaxLines)

            Rectangle()
                .fill(Color(hex: style.questionHex).opacity(0.2))
                .frame(height: 1)

            Text(answer)
                .font(.system(size: aSize, weight: .bold))
                .foregroundColor(Color(hex: style.answerHex))
                .lineLimit(style.answerMaxLines)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: style.backgroundHex), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
        )
    }
}
