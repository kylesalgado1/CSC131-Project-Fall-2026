import SwiftUI

/// A small "i" that shows explanatory text in a popover, so the screen can stay free of gray
/// footnotes. At least 44 points square and labeled for VoiceOver; the text is read there too.
struct InfoNote: View {
    /// What the button is about: "About the leave time" is read as the button's name.
    let name: String
    let paragraphs: [String]
    @State private var isShowing = false

    init(_ name: String, _ paragraphs: [String]) {
        self.name = name
        self.paragraphs = paragraphs
    }

    init(_ name: String, _ paragraph: String) {
        self.init(name, [paragraph])
    }

    var body: some View {
        Button {
            isShowing = true
        } label: {
            Image(systemName: "info.circle")
                .font(.title3)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityHint("Shows an explanation")
        .popover(isPresented: $isShowing) {
            // Short text fits as it is; long text, or large type, scrolls.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .frame(minWidth: 260, idealWidth: 320, maxWidth: 360)
            .presentationCompactAdaptation(.popover)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
    }
}
