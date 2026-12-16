import AppKit

struct WallpaperFrame {
    let image: CGImage
    let wallpaper: Wallpaper
    let aspect: Double
}

@MainActor
final class WallpaperSurface: NSView {
    private let outgoing = CALayer()
    private let incoming = CALayer()
    private var outgoingImage: CGImage?
    private var frameContent: WallpaperFrame?
    private var transitionEnd: CFTimeInterval = 0
    private var lastChange: CFTimeInterval = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        for imageLayer in [outgoing, incoming] {
            imageLayer.contentsGravity = .resizeAspectFill
            layer?.addSublayer(imageLayer)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoing.frame = bounds
        incoming.frame = bounds
        CATransaction.commit()
    }

    func display(_ frame: WallpaperFrame) {
        let previous = frameContent
        guard previous?.image !== frame.image else { return }
        frameContent = frame
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let previous, previous.wallpaper != frame.wallpaper || previous.aspect != frame.aspect {
            let opacity = now < transitionEnd ? incoming.presentation()?.opacity ?? 0 : 1
            outgoingImage = visibleImage(current: previous.image, opacity: CGFloat(opacity)) ?? previous.image
            outgoing.contents = outgoingImage
            incoming.contents = frame.image

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = now - lastChange < 0.18 ? 0.14 : 0.42
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.20, 0.72, 0.33, 1)
            incoming.add(fade, forKey: "wallpaperFade")
            transitionEnd = now + fade.duration
            lastChange = now
        } else {
            incoming.contents = frame.image
        }
        CATransaction.commit()
    }

    private func visibleImage(current: CGImage, opacity: CGFloat) -> CGImage? {
        guard opacity < 1, let base = outgoingImage else { return current }
        if opacity <= 0 { return base }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: current.width, height: current.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }

        let width = CGFloat(current.width)
        let height = CGFloat(current.height)
        let scale = max(width / CGFloat(base.width), height / CGFloat(base.height))
        let baseWidth = CGFloat(base.width) * scale
        let baseHeight = CGFloat(base.height) * scale
        context.draw(base, in: CGRect(x: (width - baseWidth) / 2, y: (height - baseHeight) / 2,
                                      width: baseWidth, height: baseHeight))
        context.setAlpha(opacity)
        context.draw(current, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
