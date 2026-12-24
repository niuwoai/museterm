import AppKit
import QuartzCore

/// Lightweight, 100% click-through full-screen GPU confetti celebration window triggered by
/// `host.ui.celebrate` (e.g. when a user finishes all onboarding todo items).
/// Respects macOS Reduce Motion accessibility setting and auto-cleans up after finishing.
@MainActor
final class PluginCelebrationOverlay {
    static let shared = PluginCelebrationOverlay()

    private var activeWindow: NSWindow?
    private var dismissWorkItem: DispatchWorkItem?

    private init() {}

    func triggerConfetti() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        dismissImmediately()

        let screen = NSApp.keyWindow?.screen
            ?? NSApp.mainWindow?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }

        let window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false

        let hostView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        hostView.wantsLayer = true
        hostView.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = hostView

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            addReducedMotionGlow(to: hostView, size: screen.frame.size)
        } else {
            addConfettiEmitters(to: hostView, size: screen.frame.size)
        }

        window.orderFrontRegardless()
        activeWindow = window

        let work = DispatchWorkItem { [weak self] in
            self?.dismissImmediately()
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.8, execute: work)
    }

    func dismissImmediately() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        activeWindow?.orderOut(nil)
        activeWindow?.contentView = nil
        activeWindow = nil
    }

    private func addConfettiEmitters(to view: NSView, size: CGSize) {
        guard let rootLayer = view.layer else { return }

        let palette: [NSColor] = [
            NSColor(srgbRed: 0.95, green: 0.69, blue: 0.64, alpha: 1), // peach
            NSColor(srgbRed: 0.95, green: 0.81, blue: 0.45, alpha: 1), // butter gold
            NSColor(srgbRed: 0.72, green: 0.81, blue: 0.54, alpha: 1), // grass green
            NSColor(srgbRed: 0.77, green: 0.71, blue: 0.86, alpha: 1), // lilac
            NSColor(srgbRed: 0.42, green: 0.72, blue: 0.96, alpha: 1), // sky blue
            NSColor(srgbRed: 0.99, green: 0.96, blue: 0.88, alpha: 1), // cream
        ]

        // Left & right celebratory cannons + gentle top shower
        let cannons: [(pos: CGPoint, size: CGSize, shape: CAEmitterLayerEmitterShape, angle: CGFloat, spread: CGFloat, vel: CGFloat, rate: Float)] = [
            (CGPoint(x: size.width * 0.14, y: size.height * 0.12), CGSize(width: 12, height: 12), .point, .pi * 0.36, 0.52, 760, 14),
            (CGPoint(x: size.width * 0.86, y: size.height * 0.12), CGSize(width: 12, height: 12), .point, .pi * 0.64, 0.52, 760, 14),
            (CGPoint(x: size.width * 0.50, y: size.height + 10), CGSize(width: size.width * 0.72, height: 4), .line, -.pi * 0.5, 0.35, 220, 10),
        ]

        var emitters: [CAEmitterLayer] = []
        for cannon in cannons {
            let emitter = CAEmitterLayer()
            emitter.emitterPosition = cannon.pos
            emitter.emitterSize = cannon.size
            emitter.emitterShape = cannon.shape
            emitter.birthRate = 1.0
            emitter.renderMode = .unordered

            emitter.emitterCells = palette.enumerated().map { idx, color in
                let cell = CAEmitterCell()
                cell.birthRate = cannon.rate
                cell.lifetime = 3.2
                cell.lifetimeRange = 0.7
                cell.velocity = cannon.vel
                cell.velocityRange = 180
                cell.emissionLongitude = cannon.angle
                cell.emissionRange = cannon.spread
                cell.yAcceleration = -380
                cell.spin = idx.isMultiple(of: 2) ? 3.8 : -3.8
                cell.spinRange = 2.6
                cell.scale = 0.62
                cell.scaleRange = 0.28
                cell.alphaSpeed = -0.26
                cell.color = color.cgColor
                cell.contents = confettiSprite(isCircle: idx % 3 == 0)
                return cell
            }
            rootLayer.addSublayer(emitter)
            emitters.append(emitter)
        }

        // Stop emitting after a crisp 0.75s burst so particles fall & vanish cleanly
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
            for emitter in emitters {
                emitter.birthRate = 0
            }
        }
    }

    private func addReducedMotionGlow(to view: NSView, size: CGSize) {
        guard let rootLayer = view.layer else { return }
        let ring = CAShapeLayer()
        let diameter: CGFloat = min(size.width, size.height) * 0.42
        let rect = CGRect(
            x: (size.width - diameter) * 0.5,
            y: (size.height - diameter) * 0.5,
            width: diameter,
            height: diameter
        )
        ring.path = CGPath(ellipseIn: rect, transform: nil)
        ring.fillColor = NSColor(srgbRed: 0.95, green: 0.81, blue: 0.45, alpha: 0.14).cgColor
        ring.strokeColor = NSColor(srgbRed: 0.72, green: 0.81, blue: 0.54, alpha: 0.55).cgColor
        ring.lineWidth = 3
        rootLayer.addSublayer(ring)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        fade.beginTime = CACurrentMediaTime() + 0.9
        fade.duration = 0.9
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        ring.add(fade, forKey: "fadeOut")
    }

    private func confettiSprite(isCircle: Bool) -> CGImage? {
        let size = CGSize(width: 14, height: isCircle ? 14 : 9)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        if isCircle {
            NSBezierPath(ovalIn: NSRect(origin: .zero, size: size)).fill()
        } else {
            NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 2.5, yRadius: 2.5).fill()
        }
        image.unlockFocus()
        var rect = NSRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
