import AppKit
import CoreGraphics
import Foundation
import Observation

@MainActor
final class FlameIconRenderer {
    static let logicalSize = NSSize(width: 18, height: 18)
    static let scaleFactor: CGFloat = 2.0
    static let pixelSize = 36 // @2x Retina crisp rendering (18pt × 2)

    private struct AppearanceKey: Hashable {
        let tier: BurnTier
        let isFiveHourOverLimit: Bool
        let highContrast: Bool
    }

    private struct BakedPair {
        let light: CGImage
        let dark: CGImage
        let image: NSImage
    }

    // Standard pre-baked CGImage frames (51 total):
    // 1 Idle template + 2 Idle+5h>=85% + 8 Cruise (4×2) + 24 Boost (12×2) + 16 Overdrive (8×2)
    private let idleTemplateCG: CGImage
    private let idleTemplateImage: NSImage
    private let idleOverLimitPair: BakedPair
    private let cruisePairs: [BakedPair]
    private let boostPairs: [BakedPair]
    private let overdrivePairs: [BakedPair]

    // High-contrast variants baked lazily only when requested.
    private var highContrastCache: [AppearanceKey: [BakedPair]] = [:]

    var prebakedStandardFrameCount: Int {
        1 + 2 + (cruisePairs.count * 2) + (boostPairs.count * 2) + (overdrivePairs.count * 2)
    }

    init() {
        let idleCG = Self.bakeCGImage { ctx in
            Self.drawIdleTemplate(in: ctx)
        }
        self.idleTemplateCG = idleCG
        let idleImg = NSImage(cgImage: idleCG, size: Self.logicalSize)
        idleImg.isTemplate = true
        self.idleTemplateImage = idleImg

        self.idleOverLimitPair = Self.makePair(
            lightDraw: { Self.drawIdleOverLimit(in: $0, isDark: false, highContrast: false) },
            darkDraw: { Self.drawIdleOverLimit(in: $0, isDark: true, highContrast: false) }
        )

        self.cruisePairs = (0..<4).map { idx in
            Self.makePair(
                lightDraw: { Self.drawCruise(in: $0, frameIndex: idx, isDark: false, highContrast: false) },
                darkDraw: { Self.drawCruise(in: $0, frameIndex: idx, isDark: true, highContrast: false) }
            )
        }

        self.boostPairs = (0..<12).map { idx in
            Self.makePair(
                lightDraw: { Self.drawBoost(in: $0, frameIndex: idx, isDark: false, highContrast: false) },
                darkDraw: { Self.drawBoost(in: $0, frameIndex: idx, isDark: true, highContrast: false) }
            )
        }

        self.overdrivePairs = (0..<8).map { idx in
            Self.makePair(
                lightDraw: { Self.drawOverdrive(in: $0, frameIndex: idx, isDark: false, highContrast: false) },
                darkDraw: { Self.drawOverdrive(in: $0, frameIndex: idx, isDark: true, highContrast: false) }
            )
        }
    }

    func frameCount(for tier: BurnTier) -> Int {
        switch tier {
        case .idle: 1
        case .cruise: 4
        case .boost: 12
        case .overdrive: 8
        }
    }

    func staticKeyframeIndex(for tier: BurnTier) -> Int {
        switch tier {
        case .idle: 0
        case .cruise: 2
        case .boost: 2
        case .overdrive: 3
        }
    }

    func frame(for tier: BurnTier, index: Int) -> NSImage {
        frame(for: tier, isFiveHourOverLimit: false, index: index, highContrast: false)
    }

    func frame(
        for tier: BurnTier,
        isFiveHourOverLimit: Bool,
        index: Int,
        highContrast: Bool = false
    ) -> NSImage {
        if tier == .idle && !isFiveHourOverLimit {
            return idleTemplateImage
        }

        if highContrast {
            let key = AppearanceKey(tier: tier, isFiveHourOverLimit: isFiveHourOverLimit, highContrast: true)
            let pairs = highContrastPairs(for: key)
            return pairs[abs(index) % max(1, pairs.count)].image
        }

        switch tier {
        case .idle:
            return idleOverLimitPair.image
        case .cruise:
            return cruisePairs[abs(index) % cruisePairs.count].image
        case .boost:
            return boostPairs[abs(index) % boostPairs.count].image
        case .overdrive:
            return overdrivePairs[abs(index) % overdrivePairs.count].image
        }
    }

    /// Exposed for unit testing to verify appearance-specific pixels and non-template rendering.
    func bakedCGImage(
        for tier: BurnTier,
        isFiveHourOverLimit: Bool = false,
        index: Int = 0,
        isDark: Bool,
        highContrast: Bool = false
    ) -> CGImage {
        if tier == .idle && !isFiveHourOverLimit {
            return idleTemplateCG
        }
        let pair: BakedPair
        if highContrast {
            let key = AppearanceKey(tier: tier, isFiveHourOverLimit: isFiveHourOverLimit, highContrast: true)
            let pairs = highContrastPairs(for: key)
            pair = pairs[abs(index) % pairs.count]
        } else {
            switch tier {
            case .idle: pair = idleOverLimitPair
            case .cruise: pair = cruisePairs[abs(index) % cruisePairs.count]
            case .boost: pair = boostPairs[abs(index) % boostPairs.count]
            case .overdrive: pair = overdrivePairs[abs(index) % overdrivePairs.count]
            }
        }
        return isDark ? pair.dark : pair.light
    }

    private func highContrastPairs(for key: AppearanceKey) -> [BakedPair] {
        if let existing = highContrastCache[key] {
            return existing
        }
        let count = frameCount(for: key.tier)
        let built: [BakedPair] = (0..<count).map { idx in
            switch key.tier {
            case .idle:
                return Self.makePair(
                    lightDraw: { Self.drawIdleOverLimit(in: $0, isDark: false, highContrast: true) },
                    darkDraw: { Self.drawIdleOverLimit(in: $0, isDark: true, highContrast: true) }
                )
            case .cruise:
                return Self.makePair(
                    lightDraw: { Self.drawCruise(in: $0, frameIndex: idx, isDark: false, highContrast: true) },
                    darkDraw: { Self.drawCruise(in: $0, frameIndex: idx, isDark: true, highContrast: true) }
                )
            case .boost:
                return Self.makePair(
                    lightDraw: { Self.drawBoost(in: $0, frameIndex: idx, isDark: false, highContrast: true) },
                    darkDraw: { Self.drawBoost(in: $0, frameIndex: idx, isDark: true, highContrast: true) }
                )
            case .overdrive:
                return Self.makePair(
                    lightDraw: { Self.drawOverdrive(in: $0, frameIndex: idx, isDark: false, highContrast: true) },
                    darkDraw: { Self.drawOverdrive(in: $0, frameIndex: idx, isDark: true, highContrast: true) }
                )
            }
        }
        highContrastCache[key] = built
        return built
    }

    // MARK: - Baking & O(1) Blit Wrapper

    private static func makePair(
        lightDraw: (CGContext) -> Void,
        darkDraw: (CGContext) -> Void
    ) -> BakedPair {
        let lightCG = bakeCGImage(draw: lightDraw)
        let darkCG = bakeCGImage(draw: darkDraw)

        let image = NSImage(size: logicalSize, flipped: false) { dstRect in
            guard let cgContext = NSGraphicsContext.current?.cgContext else {
                return false
            }
            let isDarkBar = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            cgContext.interpolationQuality = .high
            cgContext.draw(isDarkBar ? darkCG : lightCG, in: dstRect)
            return true
        }
        image.isTemplate = false
        return BakedPair(light: lightCG, dark: darkCG, image: image)
    }

    private static func bakeCGImage(draw: (CGContext) -> Void) -> CGImage {
        let size = pixelSize
        let space = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: bitmapInfo
        )!
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
        // Draw directly in 18×18pt logical coordinates (bottom-up CoreGraphics space).
        ctx.scaleBy(x: scaleFactor, y: scaleFactor)
        draw(ctx)
        return ctx.makeImage()!
    }

    // MARK: - 1. Idle (Template)

    private static func drawIdleTemplate(in ctx: CGContext) {
        let outer = flamePath(
            centerX: 9.0,
            baseY: 2.5,
            width: 8.6,
            height: 10.0,
            tipLeanX: 0.0,
            wobble: 0.0
        )
        ctx.saveGState()
        ctx.addPath(outer)
        ctx.setFillColor(rgba(0x000000, alpha: 0.55))
        ctx.fillPath()
        ctx.addPath(outer)
        ctx.setStrokeColor(rgba(0x000000, alpha: 0.88))
        ctx.setLineWidth(1.1)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: - 2. Idle + 5h >= 85% (Non-template Static Alert)

    private static func drawIdleOverLimit(in ctx: CGContext, isDark: Bool, highContrast: Bool) {
        let outer = flamePath(
            centerX: 8.6,
            baseY: 2.5,
            width: 8.6,
            height: 10.0,
            tipLeanX: 0.0,
            wobble: 0.0
        )
        ctx.saveGState()
        ctx.addPath(outer)
        if isDark {
            ctx.setFillColor(rgba(0x9CA3AF, alpha: highContrast ? 0.90 : 0.72))
        } else {
            ctx.setFillColor(rgba(0x6B7280, alpha: highContrast ? 0.82 : 0.62))
        }
        ctx.fillPath()

        ctx.addPath(outer)
        ctx.setStrokeColor(rgba(isDark ? 0xE5E7EB : 0x374151, alpha: highContrast ? 1.0 : 0.92))
        ctx.setLineWidth(highContrast ? 1.0 : 0.85)
        ctx.strokePath()
        ctx.restoreGState()

        drawAlertDot(in: ctx, isDark: isDark, alpha: 1.0)
    }

    // MARK: - 3. Cruise (Pure Teal/Mint, 4 frames, 2 fps)

    private static let cruiseScaleY: [CGFloat] = [0.96, 1.00, 1.05, 1.00]
    private static let cruiseScaleX: [CGFloat] = [1.02, 1.00, 0.98, 1.00]
    private static let cruiseSwayX: [CGFloat] = [0.00, 0.25, 0.00, -0.25]
    private static let cruiseCoreAlpha: [CGFloat] = [0.72, 0.84, 0.95, 0.84]

    private static func drawCruise(in ctx: CGContext, frameIndex: Int, isDark: Bool, highContrast: Bool) {
        let i = abs(frameIndex) % 4
        let height = 12.0 * cruiseScaleY[i]
        let width = 9.4 * cruiseScaleX[i]
        let sway = cruiseSwayX[i]
        let coreAlpha = highContrast ? 1.0 : cruiseCoreAlpha[i]
        let rimWidth: CGFloat = highContrast ? 0.90 : 0.75

        let outer = flamePath(
            centerX: 9.0,
            baseY: 2.5,
            width: width,
            height: height,
            tipLeanX: sway,
            wobble: sway * 0.35
        )

        ctx.saveGState()
        if isDark {
            ctx.setShadow(
                offset: CGSize(width: 0, height: -0.3),
                blur: 1.5,
                color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35)
            )
        }
        fillLinearGradient(
            in: ctx,
            path: outer,
            colors: isDark
                ? [rgba(0x14B8A6, alpha: 1.0), rgba(0x2DD4BF, alpha: 1.0)]
                : [rgba(0x0F766E, alpha: 1.0), rgba(0x0D9488, alpha: 1.0)],
            locations: [0.0, 1.0],
            start: CGPoint(x: 9.0, y: 2.5),
            end: CGPoint(x: 9.0 + sway, y: 2.5 + height)
        )
        ctx.restoreGState()

        // Pure mint inner core (zero warm-gold).
        let inner = flamePath(
            centerX: 9.0 + sway * 0.25,
            baseY: 3.6,
            width: 4.4 * cruiseScaleX[i],
            height: 5.8 * cruiseScaleY[i],
            tipLeanX: sway * 0.4,
            wobble: 0.0
        )
        ctx.saveGState()
        if isDark {
            ctx.addPath(inner)
            ctx.setFillColor(rgba(0xCCFBF1, alpha: min(1.0, 0.90 * coreAlpha / 0.95)))
            ctx.fillPath()
        } else {
            fillLinearGradient(
                in: ctx,
                path: inner,
                colors: [
                    rgba(0x34D399, alpha: coreAlpha),
                    rgba(0x99F6E4, alpha: coreAlpha),
                ],
                locations: [0.0, 1.0],
                start: CGPoint(x: 9.0, y: 3.6),
                end: CGPoint(x: 9.0 + sway * 0.4, y: 3.6 + 5.8 * cruiseScaleY[i])
            )
        }

        // Rim stroke for light bar & High Contrast clarity.
        if !isDark || highContrast {
            ctx.addPath(outer)
            ctx.setStrokeColor(rgba(isDark ? 0xCCFBF1 : 0x064E3B, alpha: highContrast ? 0.52 : 0.32))
            ctx.setLineWidth(rimWidth)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    // MARK: - 4. Boost (Amber-Orange dual-layer + macro spark, 12 frames, 6 fps)

    private static let boostOuterSway: [CGFloat] = [0.0, 0.55, 0.85, 0.10, -0.75, -0.45]
    private static let boostInnerSway: [CGFloat] = [0.0, -0.80, -1.10, 0.20, 1.05, 0.75]
    private static let boostScaleY: [CGFloat] = [0.97, 1.03, 1.06, 0.99, 1.04, 0.98]

    private static let boostSparks: [Int: (x: CGFloat, y: CGFloat, r: CGFloat, alpha: CGFloat)] = [
        3: (11.5, 11.5, 0.90, 0.95),
        4: (12.5, 13.4, 0.75, 0.80),
        5: (13.4, 15.2, 0.55, 0.50),
        6: (14.2, 16.8, 0.40, 0.15),
    ]

    private static func drawBoost(in ctx: CGContext, frameIndex: Int, isDark: Bool, highContrast: Bool) {
        let macro = abs(frameIndex) % 12
        let i = macro % 6
        let height = 13.5 * boostScaleY[i]
        let width: CGFloat = 11.0
        let outerSway = boostOuterSway[i]
        let innerSway = boostInnerSway[i]
        let rimWidth: CGFloat = highContrast ? 0.90 : 0.75

        // Secondary twin-lick shoulder flame for unmistakable Boost silhouette.
        let side = flamePath(
            centerX: 6.4,
            baseY: 3.6,
            width: 4.5,
            height: 6.6 * (2.0 - boostScaleY[i]),
            tipLeanX: -0.9 + outerSway * 0.25,
            wobble: -0.3
        )
        ctx.saveGState()
        ctx.addPath(side)
        ctx.setFillColor(rgba(isDark ? 0xF97316 : 0xC2410C, alpha: 0.88))
        ctx.fillPath()
        ctx.restoreGState()

        let outer = flamePath(
            centerX: 9.0,
            baseY: 2.5,
            width: width,
            height: height,
            tipLeanX: outerSway,
            wobble: outerSway * 0.4
        )

        ctx.saveGState()
        if isDark {
            ctx.setShadow(
                offset: CGSize(width: 0, height: -0.3),
                blur: 1.5,
                color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.40)
            )
        }
        fillLinearGradient(
            in: ctx,
            path: outer,
            colors: isDark
                ? [rgba(0xF97316, alpha: 1.0), rgba(0xFB923C, alpha: 1.0)]
                : [rgba(0xC2410C, alpha: 1.0), rgba(0xD9480F, alpha: 1.0)],
            locations: [0.0, 1.0],
            start: CGPoint(x: 9.0, y: 2.5),
            end: CGPoint(x: 9.0 + outerSway, y: 2.5 + height)
        )
        ctx.restoreGState()

        // Counter-phased inner dancing tongue.
        let inner = flamePath(
            centerX: 9.0 + outerSway * 0.12,
            baseY: 3.5,
            width: 5.8,
            height: 7.4 * boostScaleY[(i + 2) % 6],
            tipLeanX: innerSway,
            wobble: innerSway * 0.25
        )
        fillLinearGradient(
            in: ctx,
            path: inner,
            colors: isDark
                ? [rgba(0xFACC15, alpha: highContrast ? 1.0 : 0.94), rgba(0xFFFBEB, alpha: highContrast ? 1.0 : 0.96)]
                : [rgba(0xF59E0B, alpha: highContrast ? 1.0 : 0.94), rgba(0xFEF3C7, alpha: highContrast ? 1.0 : 0.96)],
            locations: [0.0, 1.0],
            start: CGPoint(x: 9.0, y: 3.5),
            end: CGPoint(x: 9.0 + innerSway, y: 11.1)
        )

        if !isDark || highContrast {
            ctx.saveGState()
            ctx.addPath(outer)
            ctx.setStrokeColor(rgba(isDark ? 0xFFFBEB : 0x7C2D12, alpha: highContrast ? 0.52 : 0.32))
            ctx.setLineWidth(rimWidth)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Rising spark ONLY on macro-frames 3, 4, 5, 6.
        if let spark = boostSparks[macro] {
            ctx.saveGState()
            ctx.setFillColor(rgba(isDark ? 0xFDE047 : 0xC2410C, alpha: spark.alpha))
            ctx.fillEllipse(
                in: CGRect(x: spark.x - spark.r, y: spark.y - spark.r, width: spark.r * 2, height: spark.r * 2)
            )
            ctx.restoreGState()
        }
    }

    // MARK: - 5. Overdrive (Lava Red tripartite + Alert Dot, 8 frames, 10 fps)

    private static let overdriveJitterX: [CGFloat] = [0.0, 0.5, -0.4, 0.6, -0.6, 0.3, -0.5, 0.2]
    private static let overdriveScaleY: [CGFloat] = [1.00, 1.06, 0.96, 1.08, 0.98, 1.05, 0.95, 1.03]
    // Frame 3 is exact 1.0 for Reduce Motion static keyframe. Smooth 1.25Hz wave in 0.55..1.00.
    private static let overdriveDotAlpha: [CGFloat] = [0.78, 0.90, 0.98, 1.00, 0.90, 0.72, 0.55, 0.65]

    private static func drawOverdrive(in ctx: CGContext, frameIndex: Int, isDark: Bool, highContrast: Bool) {
        let i = abs(frameIndex) % 8
        let jitter = overdriveJitterX[i]
        let height = min(14.8, 14.2 * overdriveScaleY[i])
        let rimWidth: CGFloat = highContrast ? 0.90 : 0.75

        // Soft radial aura inside bounds on dark menu bars.
        if isDark {
            drawRadialGlow(
                in: ctx,
                center: CGPoint(x: 8.4, y: 8.0),
                radius: 7.4,
                color: rgba(0xFF453A, alpha: 0.22 + 0.06 * overdriveDotAlpha[i])
            )
        }

        // Tripartite side tongues kept strictly within x: 2.0...15.0 to clear alert dot.
        let leftWing = flamePath(
            centerX: 5.0 + jitter * 0.25,
            baseY: 3.5,
            width: 4.2,
            height: 7.2 + jitter * 1.4,
            tipLeanX: -0.9 + jitter * 0.4,
            wobble: -0.25
        )
        let rightWing = flamePath(
            centerX: 11.4 + jitter * 0.20,
            baseY: 3.5,
            width: 4.0,
            height: 6.4 - jitter * 1.1,
            tipLeanX: 0.8 - jitter * 0.3,
            wobble: 0.2
        )
        ctx.saveGState()
        ctx.setFillColor(rgba(isDark ? 0xFF6961 : 0xDC2626, alpha: 0.90))
        ctx.addPath(leftWing)
        ctx.fillPath()
        ctx.addPath(rightWing)
        ctx.fillPath()
        ctx.restoreGState()

        // Main center lava-red body clamped around x = 8.3 to clear top-right alert dot.
        let outer = flamePath(
            centerX: 8.3 + jitter * 0.3,
            baseY: 2.5,
            width: 10.6,
            height: height,
            tipLeanX: jitter * 0.85,
            wobble: jitter * 0.35
        )
        fillLinearGradient(
            in: ctx,
            path: outer,
            colors: isDark
                ? [rgba(0xFF453A, alpha: 1.0), rgba(0xFF6961, alpha: 1.0)]
                : [rgba(0xB91C1C, alpha: 1.0), rgba(0xDC2626, alpha: 1.0)],
            locations: [0.0, 1.0],
            start: CGPoint(x: 8.3, y: 2.5),
            end: CGPoint(x: 8.3 + jitter, y: 2.5 + height)
        )

        // Mid tongue.
        let mid = flamePath(
            centerX: 8.3 + jitter * 0.15,
            baseY: 3.3,
            width: 6.4,
            height: 9.2 * overdriveScaleY[(i + 1) % 8],
            tipLeanX: -jitter * 0.6,
            wobble: -jitter * 0.2
        )
        ctx.saveGState()
        ctx.addPath(mid)
        ctx.setFillColor(rgba(isDark ? 0xFB923C : 0xEA580C, alpha: highContrast ? 1.0 : 0.94))
        ctx.fillPath()
        ctx.restoreGState()

        // Hot core.
        let core = flamePath(
            centerX: 8.3,
            baseY: 4.1,
            width: 3.5,
            height: 5.0 * overdriveScaleY[(i + 3) % 8],
            tipLeanX: -jitter * 0.3,
            wobble: 0.0
        )
        ctx.saveGState()
        ctx.addPath(core)
        ctx.setFillColor(rgba(isDark ? 0xFFFFFF : 0xFEF08A, alpha: highContrast ? 1.0 : 0.96))
        ctx.fillPath()
        ctx.restoreGState()

        if !isDark || highContrast {
            ctx.saveGState()
            ctx.addPath(outer)
            ctx.setStrokeColor(rgba(isDark ? 0xFFFFFF : 0x7F1D1D, alpha: highContrast ? 0.56 : 0.36))
            ctx.setLineWidth(rimWidth)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Alternating micro-sparks: left shoulder (1-2) and right-low (5-6).
        let microColor = rgba(isDark ? 0xFDE047 : 0xEA580C, alpha: 0.90)
        ctx.saveGState()
        ctx.setFillColor(microColor)
        switch i {
        case 1:
            ctx.fillEllipse(in: CGRect(x: 2.5, y: 11.4, width: 1.2, height: 1.2))
        case 2:
            ctx.fillEllipse(in: CGRect(x: 2.0, y: 13.0, width: 1.0, height: 1.0))
        case 5:
            ctx.fillEllipse(in: CGRect(x: 13.4, y: 7.4, width: 1.2, height: 1.2))
        case 6:
            ctx.fillEllipse(in: CGRect(x: 14.0, y: 9.0, width: 1.0, height: 1.0))
        default:
            break
        }
        ctx.restoreGState()

        drawAlertDot(in: ctx, isDark: isDark, alpha: overdriveDotAlpha[i])
    }

    private static func drawAlertDot(in ctx: CGContext, isDark: Bool, alpha: CGFloat) {
        let center = CGPoint(x: 14.8, y: 14.8)
        let dotRadius: CGFloat = 1.8
        let ringRadius: CGFloat = dotRadius + 0.8

        ctx.saveGState()
        // Solid cutout ring prevents dot melting into flame body or menu bar.
        ctx.setFillColor(rgba(isDark ? 0x1C1C1E : 0xFFFFFF, alpha: 1.0))
        ctx.fillEllipse(
            in: CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2)
        )
        ctx.setFillColor(rgba(isDark ? 0xFF453A : 0xDC2626, alpha: alpha))
        ctx.fillEllipse(
            in: CGRect(x: center.x - dotRadius, y: center.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
        )
        ctx.restoreGState()
    }

    // MARK: - CoreGraphics Helpers

    private static func rgba(_ hex: UInt32, alpha: CGFloat) -> CGColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return CGColor(red: r, green: g, blue: b, alpha: alpha)
    }

    private static func flamePath(
        centerX: CGFloat,
        baseY: CGFloat,
        width: CGFloat,
        height: CGFloat,
        tipLeanX: CGFloat,
        wobble: CGFloat
    ) -> CGPath {
        let halfW = width * 0.5
        let path = CGMutablePath()
        let bottom = CGPoint(x: centerX, y: baseY)
        let tip = CGPoint(x: centerX + tipLeanX, y: baseY + height)

        path.move(to: bottom)
        path.addCurve(
            to: tip,
            control1: CGPoint(x: centerX + halfW * 1.18, y: baseY + height * 0.12),
            control2: CGPoint(x: centerX + halfW * 0.92 + wobble, y: baseY + height * 0.62)
        )
        path.addCurve(
            to: bottom,
            control1: CGPoint(x: centerX - halfW * 0.78 + wobble, y: baseY + height * 0.64),
            control2: CGPoint(x: centerX - halfW * 1.18, y: baseY + height * 0.12)
        )
        path.closeSubpath()
        return path
    }

    private static func drawRadialGlow(in ctx: CGContext, center: CGPoint, radius: CGFloat, color: CGColor) {
        let space = CGColorSpaceCreateDeviceRGB()
        let clear = color.copy(alpha: 0) ?? CGColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let gradient = CGGradient(
            colorsSpace: space,
            colors: [color, clear] as CFArray,
            locations: [0.0, 1.0]
        ) else { return }
        ctx.saveGState()
        ctx.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: [.drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }

    private static func fillLinearGradient(
        in ctx: CGContext,
        path: CGPath,
        colors: [CGColor],
        locations: [CGFloat],
        start: CGPoint,
        end: CGPoint
    ) {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let gradient = CGGradient(
            colorsSpace: space,
            colors: colors as CFArray,
            locations: locations
        ) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(
            gradient,
            start: start,
            end: end,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }
}

@MainActor
@Observable
final class FlameAnimator {
    let renderer: FlameIconRenderer

    private var animationTask: Task<Void, Never>?
    private var frameIndex = 0
    @ObservationIgnored nonisolated(unsafe) private var observerTokens: [NSObjectProtocol] = []

    private(set) var tier: BurnTier = .idle
    private(set) var isFiveHourOverLimit: Bool = false
    private(set) var isDisplayAsleep: Bool = false
    private(set) var reduceMotionEnabled: Bool
    private(set) var increaseContrastEnabled: Bool
    private(set) var currentFrameIndex: Int = 0
    private(set) var currentFrame: NSImage
    private(set) var isTimerRunning: Bool = false

    init(
        renderer: FlameIconRenderer? = nil,
        initialTier: BurnTier = .idle,
        isFiveHourOverLimit: Bool = false,
        reduceMotion: Bool? = nil,
        increaseContrast: Bool? = nil,
        observeSystemNotifications: Bool = true
    ) {
        let resolvedRenderer = renderer ?? FlameIconRenderer()
        let workspace = NSWorkspace.shared
        let initialReduceMotion = reduceMotion ?? workspace.accessibilityDisplayShouldReduceMotion
        let initialIncreaseContrast = increaseContrast ?? workspace.accessibilityDisplayShouldIncreaseContrast

        self.renderer = resolvedRenderer
        self.tier = initialTier
        self.isFiveHourOverLimit = isFiveHourOverLimit
        self.reduceMotionEnabled = initialReduceMotion
        self.increaseContrastEnabled = initialIncreaseContrast

        let startIdx = (initialTier == .idle || initialReduceMotion)
            ? resolvedRenderer.staticKeyframeIndex(for: initialTier)
            : 0
        self.frameIndex = startIdx
        self.currentFrameIndex = startIdx
        self.currentFrame = resolvedRenderer.frame(
            for: initialTier,
            isFiveHourOverLimit: isFiveHourOverLimit,
            index: startIdx,
            highContrast: initialIncreaseContrast
        )

        if observeSystemNotifications {
            registerObservers()
        }
        syncPlayback()
    }

    deinit {
        for token in observerTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        observerTokens.removeAll()
    }

    func update(tier newTier: BurnTier, isFiveHourOverLimit newOverLimit: Bool) {
        let changed = (newTier != tier) || (newOverLimit != isFiveHourOverLimit)
        tier = newTier
        isFiveHourOverLimit = newOverLimit
        if changed {
            frameIndex = 0
        }
        syncPlayback()
    }

    func updateTier(_ newTier: BurnTier) {
        update(tier: newTier, isFiveHourOverLimit: isFiveHourOverLimit)
    }

    func setDisplayAsleep(_ asleep: Bool) {
        guard isDisplayAsleep != asleep else { return }
        isDisplayAsleep = asleep
        syncPlayback()
    }

    func setAccessibilityOptions(reduceMotion: Bool, increaseContrast: Bool) {
        guard reduceMotionEnabled != reduceMotion || increaseContrastEnabled != increaseContrast else {
            return
        }
        reduceMotionEnabled = reduceMotion
        increaseContrastEnabled = increaseContrast
        syncPlayback()
    }

    func stop() {
        stopLoop()
        for token in observerTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        observerTokens.removeAll()
    }

    // MARK: - Private

    private var shouldAnimate: Bool {
        tier != .idle
            && tier.targetFPS > 0
            && !isDisplayAsleep
            && !reduceMotionEnabled
    }

    private func syncPlayback() {
        let animate = shouldAnimate
        if !animate {
            stopLoop()
            let staticIdx = renderer.staticKeyframeIndex(for: tier)
            frameIndex = staticIdx
            currentFrameIndex = staticIdx
            currentFrame = renderer.frame(
                for: tier,
                isFiveHourOverLimit: isFiveHourOverLimit,
                index: staticIdx,
                highContrast: increaseContrastEnabled
            )
            return
        }

        let boundedIdx = abs(frameIndex) % max(1, renderer.frameCount(for: tier))
        frameIndex = boundedIdx
        currentFrameIndex = boundedIdx
        currentFrame = renderer.frame(
            for: tier,
            isFiveHourOverLimit: isFiveHourOverLimit,
            index: boundedIdx,
            highContrast: increaseContrastEnabled
        )

        stopLoop()
        startLoop(for: tier)
    }

    private func startLoop(for targetTier: BurnTier) {
        let fps = targetTier.targetFPS
        guard fps > 0 else {
            isTimerRunning = false
            return
        }
        isTimerRunning = true
        let interval = Duration.seconds(1.0 / fps)

        animationTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { break }
                let count = max(1, self.renderer.frameCount(for: self.tier))
                self.frameIndex = (self.frameIndex + 1) % count
                self.currentFrameIndex = self.frameIndex
                self.currentFrame = self.renderer.frame(
                    for: self.tier,
                    isFiveHourOverLimit: self.isFiveHourOverLimit,
                    index: self.frameIndex,
                    highContrast: self.increaseContrastEnabled
                )
            }
        }
    }

    private func stopLoop() {
        animationTask?.cancel()
        animationTask = nil
        isTimerRunning = false
    }

    private func registerObservers() {
        let center = NSWorkspace.shared.notificationCenter

        let sleepToken = center.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setDisplayAsleep(true)
            }
        }

        let wakeToken = center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setDisplayAsleep(false)
            }
        }

        let a11yToken = center.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                let ws = NSWorkspace.shared
                self?.setAccessibilityOptions(
                    reduceMotion: ws.accessibilityDisplayShouldReduceMotion,
                    increaseContrast: ws.accessibilityDisplayShouldIncreaseContrast
                )
            }
        }

        observerTokens = [sleepToken, wakeToken, a11yToken]
    }
}
