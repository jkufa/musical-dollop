import SwiftUI

struct PrismInbox: View {
    @Binding var inbox: GalleryInbox

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(Color.pearl).accessibilityHidden(true)
                    Text("Inbox")
                    Spacer()
                    LetterControls(inbox: $inbox)
                }
                .font(.custom("AvenirNext-DemiBold", size: 23, relativeTo: .title2))
                HStack(spacing: 0) {
                    ScrollView {
                        message
                            .frame(maxWidth: 615, alignment: .leading)
                            .padding(.vertical, 12)
                    }
                    .frame(width: geometry.size.width * 0.51)
                    .defaultScrollAnchor(.center, for: .alignment)
                    .scrollBounceBehavior(.basedOnSize)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 12) {
                    ForEach(GalleryLetter.allCases, id: \.self) { item in
                        track(item)
                    }
                }
            }
            .padding(.horizontal, 47)
            .padding(.vertical, 30)
            .background {
                PrismLight(letter: inbox.selected)
            }
        }
    }

    private var message: some View {
        let item = inbox.selected
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(item.sender).font(.custom("AvenirNext-DemiBold", size: 17, relativeTo: .body))
                Text(item.time).foregroundStyle(Color.pearl).font(.title3)
            }
            Text(item.rawValue)
                .font(.custom("AvenirNext-Bold", size: 55, relativeTo: .largeTitle))
                .tracking(-2)
                .foregroundStyle(.linearGradient(colors: [.white, .pearl], startPoint: .top, endPoint: .bottom))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(item.message)
                .font(inbox.design.text)
                .lineSpacing(3)
                .foregroundStyle(.white.opacity(0.91))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 22) {
                LetterActions(inbox: $inbox)
                LetterStar(inbox: $inbox, letter: item)
            }
            .padding(.top, 8)
        }
    }

    private func track(_ item: GalleryLetter) -> some View {
        let active = item == inbox.selected
        let outline = RoundedRectangle(cornerRadius: 20)
        return Button {
            inbox.select(item)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle().fill(item.glow).frame(width: 9, height: 9)
                        .shadow(color: item.glow, radius: 5)
                    Text(item.sender)
                        .foregroundStyle(Color.pearl)
                        .font(.custom("AvenirNext-Medium", size: 15, relativeTo: .body))
                }
                Text(item.rawValue)
                    .font(.custom("AvenirNext-DemiBold", size: 18, relativeTo: .title3))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(active ? 0.16 : 0.05), in: outline)
            .background {
                if active {
                    outline.fill(
                        .linearGradient(
                            colors: [item.glow.opacity(0.24), .clear],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay { outline.strokeBorder(.white.opacity(active ? 0.7 : 0.18), lineWidth: 1) }
            .contentShape(outline)
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

extension GalleryLetter {
    fileprivate var glow: Color {
        switch self {
        case .radio: .crystal
        case .doors: .pressPink
        case .proofs: .pearl
        case .friday: .pressYellow
        }
    }
}

private struct PrismLight: View {
    let letter: GalleryLetter

    var body: some View {
        Canvas { context, size in
            let bounds = Path(CGRect(origin: .zero, size: size))
            let center = CGPoint(x: size.width * 0.765, y: size.height * 0.43)
            let radius = min(size.height * 0.34, size.width * 0.215)
            func glow(_ color: Color, at point: CGPoint, span: CGFloat) {
                context.fill(
                    bounds,
                    with: .radialGradient(
                        Gradient(colors: [color, .clear]),
                        center: point, startRadius: 0, endRadius: span))
            }
            glow(.cobalt.opacity(0.44), at: CGPoint(x: 0, y: size.height), span: size.width * 0.5)
            glow(.magentaGlow.opacity(0.5), at: CGPoint(x: size.width, y: center.y), span: radius * 1.8)
            glow(.cobalt.opacity(0.82), at: center, span: radius * 1.85)
            context.blendMode = .plusLighter
            for index in 0..<200 {
                let xpos = abs(sin(Double(index) * 76.45))
                let ypos = abs(cos(Double(index) * 123.456))
                let point = CGPoint(x: xpos * size.width, y: ypos * size.height)
                let dot = Path(ellipseIn: CGRect(origin: point, size: CGSize(width: 1.7, height: 1.7)))
                context.fill(dot, with: .color(.white.opacity(xpos * 0.46)))
            }
            context.translateBy(x: center.x, y: center.y)
            context.scaleBy(x: radius, y: radius)
            let lobes = CGFloat((GalleryLetter.allCases.firstIndex(of: letter) ?? 0) + 3)
            let colors = Gradient(colors: [.cobalt, letter.glow, .pearl, .magentaGlow, .pressOrange])
            let shine = GraphicsContext.Shading.linearGradient(
                colors,
                startPoint: CGPoint(x: -0.77, y: -0.55), endPoint: CGPoint(x: 0.78, y: 0.64))
            for ribbon in 0...124 {
                let part = CGFloat(ribbon) / 124
                let path = filament(part: part, lobes: lobes)
                context.opacity = 0.13 + 0.56 * pow(cos(part * .pi), 6)
                context.stroke(path, with: shine, lineWidth: 0.004)
            }
            context.opacity = 1
            for point in [CGPoint(x: -0.79, y: -0.61), CGPoint(x: 0.79, y: 0.49), CGPoint(x: 0.46, y: -0.77)] {
                context.fill(flare(at: point), with: .color(.white))
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func filament(part: CGFloat, lobes: CGFloat) -> Path {
        Path { path in
            for index in 0...240 {
                let angle = CGFloat(index) * .pi / 120
                let turn = angle * lobes + part * 3.8
                let radius = 0.68 + 0.21 * sin(turn) + 0.1 * cos(2 * angle + part * 7.8)
                let xpos = radius * cos(angle) + 0.11 * sin(turn)
                let ypos = radius * sin(angle) + 0.16 * cos(turn)
                let point = CGPoint(x: xpos, y: ypos)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }

    private func flare(at center: CGPoint) -> Path {
        Path { path in
            for index in 0..<8 {
                let angle = CGFloat(index) * .pi / 4
                let length: CGFloat = index.isMultiple(of: 2) ? 0.054 : 0.01
                let tip = CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
                if index == 0 { path.move(to: tip) } else { path.addLine(to: tip) }
            }
            path.closeSubpath()
        }
    }
}
