import SwiftUI

struct PressInbox: View {
    @Binding var inbox: GalleryInbox

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 26) {
                Text("INBOX")
                    .font(.custom("Futura-CondensedExtraBold", size: 86, relativeTo: .largeTitle))
                    .tracking(-2)
                    .fixedSize()
                Image(systemName: "envelope.fill")
                    .resizable()
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.pressInk, Color.pressPink)
                    .scaledToFit()
                    .frame(width: 70)
                    .rotationEffect(.degrees(-13))
                    .accessibilityHidden(true)
                checkers.frame(height: 39)
                LetterControls(inbox: $inbox)
                    .padding(15)
                    .background(Color.pressStock)
                    .pressBorder(offset: 4)
            }
            .frame(height: 92)
            HStack(alignment: .top, spacing: 28) {
                VStack(spacing: 13) {
                    ForEach(GalleryLetter.allCases, id: \.self) { item in
                        ticket(item)
                    }
                }
                .frame(width: 302)
                poster
            }
            .frame(maxHeight: 530)
        }
        .frame(maxWidth: 1210)
        .padding(.horizontal, 40)
        .padding(.top, 15)
        .padding(.bottom, 34)
    }

    private var checkers: some View {
        Canvas { context, size in
            let unit = size.height / 3
            let columns = Int(size.width / unit)
            for row in 0..<3 {
                for column in 0..<columns where (row + column).isMultiple(of: 2) {
                    let frame = CGRect(x: CGFloat(column) * unit, y: CGFloat(row) * unit, width: unit, height: unit)
                    context.fill(Path(frame), with: .color(.pressInk))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func ticket(_ item: GalleryLetter) -> some View {
        let active = inbox.selected == item
        return Button {
            inbox.select(item)
        } label: {
            HStack(spacing: 15) {
                Vinyl(label: item.stock)
                    .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.sender).font(.custom("AvenirNext-DemiBold", size: 14, relativeTo: .body))
                    Text(item.rawValue).font(.custom("AvenirNext-Heavy", size: 19, relativeTo: .title2))
                        .minimumScaleFactor(0.8).lineLimit(1)
                }
                Spacer(minLength: 2)
                if active {
                    Image(systemName: "arrow.right").font(.title2.bold()).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(active ? Color.pressStock : item.stock)
            .pressBorder(offset: active ? 5 : 0)
            .contentShape(.rect)
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var poster: some View {
        let item = inbox.selected
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text(item.sender).font(.custom("AvenirNext-Bold", size: 17, relativeTo: .body))
                    Text(item.time).font(.system(.body, design: .monospaced, weight: .medium))
                    Spacer()
                    LetterStar(inbox: $inbox, letter: item)
                }
                Text(item.rawValue)
                    .font(.custom("Futura-Bold", size: 48, relativeTo: .largeTitle))
                    .tracking(-1.7)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Rectangle().frame(height: 3)
                Text(item.message)
                    .font(inbox.design.text)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                LetterActions(inbox: $inbox)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .background(Color.pressStock)
        .pressBorder(offset: 7)
        .overlay(alignment: .bottomTrailing) {
            if !inbox.replying {
                Burst()
                    .fill(item.stock)
                    .overlay { Burst().stroke(Color.pressInk, lineWidth: 3) }
                    .overlay {
                        Image(systemName: "face.smiling")
                            .resizable().scaledToFit().frame(width: 52)
                            .accessibilityHidden(true)
                    }
                    .frame(width: 114, height: 114)
                    .rotationEffect(.degrees(13))
                    .offset(x: 17, y: 19)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension GalleryLetter {
    fileprivate var stock: Color {
        switch self {
        case .radio: .pressPink
        case .doors: .pressOrange
        case .proofs: .pressPink
        case .friday: .crystal
        }
    }
}

private struct Vinyl: View {
    let label: Color

    var body: some View {
        ZStack {
            Circle().fill(Color.pressInk)
            ForEach(1...4, id: \.self) { index in
                Circle().strokeBorder(.white.opacity(0.3), lineWidth: 0.6)
                    .padding(CGFloat(index) * 2.8)
            }
            Circle().fill(label).padding(16)
            Circle().fill(Color.pressInk).padding(24)
        }
        .accessibilityHidden(true)
    }
}

private struct Burst: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for point in 0..<32 {
                let radius = rect.width * (point.isMultiple(of: 2) ? 0.5 : 0.38)
                let phase = CGFloat(point) * .pi / 16
                let tip = CGPoint(x: rect.midX + cos(phase) * radius, y: rect.midY + sin(phase) * radius)
                if point == 0 { path.move(to: tip) } else { path.addLine(to: tip) }
            }
            path.closeSubpath()
        }
    }
}

extension View {
    func pressBorder(offset: CGFloat) -> some View {
        overlay { Rectangle().strokeBorder(Color.pressInk, lineWidth: 3).allowsHitTesting(false) }
            .background { Color.pressInk.offset(x: offset, y: offset) }
    }
}
