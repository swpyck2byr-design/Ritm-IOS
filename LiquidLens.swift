import SwiftUI

/// Применяет шейдер-линзу к слою. `x` и `lift` анимируются вместе с пружиной,
/// поэтому линза плавно перетекает между вкладками и «приподнимается» при перетаскивании.
struct LiquidLensEffect: ViewModifier, Animatable {
    var x: CGFloat
    var lift: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x, lift) }
        set {
            x = newValue.first
            lift = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let grow = 1 + 0.12 * lift
        let w = width * grow
        let h = height * grow
        let rectX = x - (w - width) / 2
        let rectY = y - (h - height) / 2

        content.layerEffect(
            ShaderLibrary.liquidLens(
                .float4(Float(rectX), Float(rectY), Float(w), Float(h)),
                .float(Float(1.18 + 0.12 * lift)),
                .float(Float(0.30 + 0.10 * lift)),
                .float(0.06)
            ),
            maxSampleOffset: CGSize(width: 40, height: 40)
        )
    }
}

extension View {
    func liquidLens(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, lift: CGFloat) -> some View {
        modifier(LiquidLensEffect(x: x, lift: lift, y: y, width: width, height: height))
    }
}

/// Блик и светлая кромка стеклянной «капли».
struct LensHighlight: View {
    var body: some View {
        ZStack {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.85), location: 0.0),
                            .init(color: Color.white.opacity(0.0), location: 0.45),
                            .init(color: Color.white.opacity(0.35), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.4
                )
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
                .padding(2)
        }
        .allowsHitTesting(false)
    }
}
