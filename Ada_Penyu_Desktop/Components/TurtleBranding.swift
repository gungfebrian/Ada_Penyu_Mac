import SwiftUI

struct TurtleAppIconMark: View {
    let size: CGFloat

    var body: some View {
        Image("TurtleAppIcon")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct TurtleBrandMark: View {
    let size: CGFloat
    var background: Color = AdaColors.brandBlue

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(background)
            .frame(width: size, height: size)
            .overlay {
                Image("Turtle")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.18)
                    .foregroundStyle(.white)
            }
    }
}

private extension Color {
    static let turtlePinNavy = Color(red: 0, green: 46 / 255, blue: 73 / 255) // #002E49
    static let turtlePinMuted = Color(red: 146 / 255, green: 167 / 255, blue: 175 / 255) // #92A7AF
}

/// Circular head with a soft, rounded drop tip matching Mobile `TurtlePinShape`.
private struct TurtlePinShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: w * 0.5, y: 0))
        path.addCurve(to: CGPoint(x: w, y: w * 0.5),
                      control1: CGPoint(x: w * 0.776, y: 0), control2: CGPoint(x: w, y: w * 0.224))
        path.addCurve(to: CGPoint(x: w * 0.65, y: w * 0.977),
                      control1: CGPoint(x: w, y: w * 0.725), control2: CGPoint(x: w * 0.855, y: w * 0.916))
        path.addCurve(to: CGPoint(x: w * 0.5, y: h),
                      control1: CGPoint(x: w * 0.57, y: h * 0.94), control2: CGPoint(x: w * 0.55, y: h))
        path.addCurve(to: CGPoint(x: w * 0.35, y: w * 0.977),
                      control1: CGPoint(x: w * 0.45, y: h), control2: CGPoint(x: w * 0.43, y: h * 0.94))
        path.addCurve(to: CGPoint(x: 0, y: w * 0.5),
                      control1: CGPoint(x: w * 0.145, y: w * 0.916), control2: CGPoint(x: 0, y: w * 0.725))
        path.addCurve(to: CGPoint(x: w * 0.5, y: 0),
                      control1: CGPoint(x: 0, y: w * 0.224), control2: CGPoint(x: w * 0.224, y: 0))
        path.closeSubpath()
        return path
    }
}

/// Seamless teardrop map pin matching Mobile `TurtleMapPinView` (`52 × 64`, `anchor: .bottom`).
struct PenyuMapPinShape: Shape {
    func path(in rect: CGRect) -> Path {
        TurtlePinShape().path(in: rect)
    }
}

struct TurtleMapPin: View {
    enum PinState: Equatable {
        case selected
        case linked
        case other
    }

    static let size = CGSize(width: 52, height: 64)

    let state: PinState
    var count: Int = 1
    var showsCount: Bool = false
    var isUnknown: Bool = false

    init(state: PinState, count: Int = 1, showsCount: Bool = false, isUnknown: Bool = false) {
        self.state = state
        self.count = count
        self.showsCount = showsCount
        self.isUnknown = isUnknown
    }

    init(isSelected: Bool, count: Int = 1, showsCount: Bool = false, isUnknown: Bool = false) {
        self.state = isSelected ? .selected : .other
        self.count = count
        self.showsCount = showsCount
        self.isUnknown = isUnknown
    }

    private var fillColor: Color {
        switch state {
        case .selected: Color.turtlePinNavy
        case .linked: Color.turtlePinMuted
        case .other: .white
        }
    }

    private var iconColor: Color {
        state == .other ? Color.turtlePinNavy : .white
    }

    var body: some View {
        TurtlePinShape()
            .fill(fillColor)
            .frame(width: Self.size.width, height: Self.size.height)
            .overlay(alignment: .top) {
                Group {
                    if showsCount && count > 1 {
                        Text("\(count)")
                            .font(.system(size: 20, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 6)
                    } else if isUnknown {
                        Text("?")
                            .font(.system(size: 20, weight: .bold))
                    } else {
                        Image("TurtleMapPinIcon")
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 34, height: 34)
                    }
                }
                .foregroundStyle(iconColor)
                .frame(width: Self.size.width, height: Self.size.width)
            }
            .overlay(alignment: .topTrailing) {
                if count > 1 && !showsCount {
                    badge(count).offset(x: 5, y: -5)
                }
            }
            .shadow(color: .black.opacity(0.2), radius: 4, y: 3)
            .contentShape(Rectangle())
    }

    private func badge(_ number: Int) -> some View {
        Text("\(number)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.turtlePinNavy, in: Capsule())
            .overlay(Capsule().stroke(.white, lineWidth: 1.5))
    }
}

struct PinPointerTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
