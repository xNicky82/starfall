import CoreMotion
import CoreLocation
import simd

/// Which way the phone is pointing, in degrees clockwise from true north.
///
/// Built from the motion chip (accelerometer, gyroscope and magnetometer fused by iOS into an attitude
/// referenced to true north), so it holds steady when you tilt or walk, unlike a raw compass reading.
/// "Pointing" means the top edge of the phone while it lies flat-ish, blending to the back of the phone
/// (where the camera looks) as you raise it upright. Hold it either way, aim it at a friend, and their
/// orb sits straight ahead.
final class Compass {
    static let shared = Compass()

    private let motion = CMMotionManager()
    private let queue = OperationQueue()
    private var smoothed: SIMD2<Double>?      // unit vector (north, east), low-passed so the field never jitters
    private var lastFix = Date.distantPast

    /// Degrees clockwise from true north, or nil until the first good reading.
    private(set) var heading: Double?
    /// The magnetometer's own estimate of how far off it could be (degrees); nil when unknown.
    private(set) var accuracy: Double?
    /// CoreLocation's tilt-compensated heading, used when the motion chip can't give a true-north attitude.
    var fallback: CLHeading? { didSet { if !running || Date().timeIntervalSince(lastFix) > 1 { useFallback() } } }

    private var running = false

    func start() {
        guard !running else { return }
        running = true
        queue.maxConcurrentOperationCount = 1
        let frames = CMMotionManager.availableAttitudeReferenceFrames()
        guard motion.isDeviceMotionAvailable, frames.contains(.xTrueNorthZVertical) else { running = false; return }
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.showsDeviceMovementDisplay = true // lets iOS ask for a figure-eight when the magnetometer needs it
        motion.startDeviceMotionUpdates(using: .xTrueNorthZVertical, to: queue) { [weak self] m, _ in
            guard let self, let m else { return }
            self.update(m)
        }
    }

    func stop() {
        guard running else { return }
        running = false
        motion.stopDeviceMotionUpdates()
    }

    private func update(_ m: CMDeviceMotion) {
        // Reference frame: x = true north, y = west, z = up. Find which way round the attitude quaternion goes by
        // checking that it carries the measured gravity onto "down"; then carry the phone's pointing axes the same way.
        let q = simd_quatd(ix: m.attitude.quaternion.x, iy: m.attitude.quaternion.y, iz: m.attitude.quaternion.z, r: m.attitude.quaternion.w)
        let g = SIMD3(m.gravity.x, m.gravity.y, m.gravity.z)
        let down = SIMD3<Double>(0, 0, -1)
        let rot = simd_dot(q.act(g), down) >= simd_dot(q.inverse.act(g), down) ? q : q.inverse

        let top = rot.act(SIMD3(0, 1, 0))      // the top edge
        let back = rot.act(SIMD3(0, 0, -1))    // out of the back, where the camera looks
        let flat = min(1, max(0, abs(g.z)))    // 1 lying flat, 0 held upright
        var v = SIMD2(top.x, -top.y) * flat + SIMD2(back.x, -back.y) * (1 - flat)  // (north, east)
        let len = simd_length(v)
        guard len > 0.05 else { return }       // pointing straight up or down: no meaningful heading
        v /= len

        // gentle low-pass on the unit vector (no wrap-around jumps at north)
        let s = smoothed.map { simd_normalize($0 * 0.82 + v * 0.18) } ?? v
        smoothed = s
        let deg = (atan2(s.y, s.x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        DispatchQueue.main.async {
            self.heading = deg
            self.accuracy = self.fallback.map { $0.headingAccuracy }
            self.lastFix = Date()
        }
    }

    private func useFallback() {
        guard let h = fallback, h.headingAccuracy >= 0 else { return }
        heading = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
        accuracy = h.headingAccuracy
    }
}
