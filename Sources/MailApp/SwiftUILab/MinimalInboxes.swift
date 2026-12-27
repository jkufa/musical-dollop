import SwiftUI

struct QuietInbox: View {
    @Binding var inbox: GalleryInbox

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Inbox").font(.custom("HelveticaNeue-Medium", size: 34, relativeTo: .largeTitle))
                    Text(GalleryLetter.allCases.count, format: .number)
                        .font(.title).foregroundStyle(.secondary)
                    Spacer()
                    LetterControls(inbox: $inbox)
                }
                .padding(.bottom, 22)
                ForEach(GalleryLetter.allCases, id: \.self) { letter in
                    Rectangle().fill(.primary.opacity(0.12)).frame(height: 1)
                    row(letter)
                }
            }
            .frame(maxWidth: 814)
            .padding(.horizontal, 72)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
    }

    private func row(_ letter: GalleryLetter) -> some View {
        let current = letter == inbox.selected
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 22) {
                Button {
                    inbox.select(letter)
                } label: {
                    HStack(spacing: 0) {
                        Text(letter.sender)
                            .fontWeight(current ? .semibold : .regular)
                            .frame(width: 168, alignment: .leading)
                        Text(letter.rawValue)
                            .fontWeight(current ? .semibold : .regular)
                            .foregroundStyle(current ? Color.graphiteInk : .graphiteInk.opacity(0.72))
                        Spacer()
                        Text(letter.time)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .font(.custom("HelveticaNeue", size: 17, relativeTo: .body))
                    .frame(height: 62)
                    .contentShape(.rect)
                }
                .accessibilityAddTraits(current ? .isSelected : [])
                LetterStar(inbox: $inbox, letter: letter)
            }
            if current {
                VStack(alignment: .leading, spacing: 14) {
                    Text(letter.message)
                        .font(inbox.design.text)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                    LetterActions(inbox: $inbox)
                }
                .padding(.leading, 168)
                .padding(.trailing, 66)
                .padding(.bottom, 13)
            }
        }
    }
}

struct FolioInbox: View {
    @Binding var inbox: GalleryInbox

    var body: some View {
        HStack(spacing: 0) {
            index
                .frame(width: 254)
            Rectangle().fill(.primary.opacity(0.21)).frame(width: 1)
                .padding(.vertical, 54)
            ScrollView {
                letter
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(.horizontal, 60)
                    .padding(.vertical, 36)
                    .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: 1260)
        .padding(.horizontal, 42)
    }

    private var index: some View {
        VStack(alignment: .leading, spacing: 34) {
            Text("Inbox")
                .font(.custom("Baskerville-Italic", size: 40, relativeTo: .largeTitle))
                .padding(.leading, 28)
            ForEach(GalleryLetter.allCases, id: \.self) { item in
                let active = item == inbox.selected
                Button {
                    inbox.select(item)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "arrow.right")
                            .accessibilityHidden(true)
                            .frame(width: 18)
                            .opacity(active ? 1 : 0)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.sender).font(.custom("GillSans", size: 15, relativeTo: .body))
                            Text(item.rawValue)
                                .font(.custom("Baskerville", size: 22, relativeTo: .title2))
                        }
                    }
                    .opacity(active ? 1 : 0.66)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private var letter: some View {
        let item = inbox.selected
        return VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                Text(item.sender).font(.custom("GillSans-SemiBold", size: 17, relativeTo: .body))
                Text(item.time).font(.custom("GillSans", size: 16, relativeTo: .body))
                    .foregroundStyle(.secondary)
                Spacer()
                LetterStar(inbox: $inbox, letter: item)
            }
            Text(item.rawValue)
                .font(.custom("Baskerville", size: 61, relativeTo: .largeTitle))
                .tracking(-1.3)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(item.message)
                .font(inbox.design.text)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                LetterActions(inbox: $inbox)
                if !inbox.replying {
                    Spacer()
                    LetterControls(inbox: $inbox)
                }
            }
            .padding(.top, 12)
        }
    }
}
