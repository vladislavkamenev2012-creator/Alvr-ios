
import Foundation
import CoreMotion
import simd

final class MotionTracker {
    private let manager = CMMotionManager()
    private let queue = OperationQueue()
    private let attitudeLock = NSLock()
    private var referenceAttitude: simd_quatf?
    var onPose: ((simd_quatf, UInt64) -> Void)?

    init() {
        queue.name = "com.alvrios.motion"
        queue.qualityOfService = .userInteractive
    }

    func start(hz: Double) {
        stop()
        guard manager.isDeviceMotionAvailable else { return }
        attitudeLock.lock()
        referenceAttitude = nil
        attitudeLock.unlock()
        manager.deviceMotionUpdateInterval = 1.0 / max(30.0, hz)
        manager.startDeviceMotionUpdates(
            using: .xArbitraryCorrectedZVertical,
            to: queue
        ) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let q = motion.attitude.quaternion
            let current = simd_quatf(ix: Float(q.x), iy: Float(q.y), iz: Float(q.z), r: Float(q.w))
            self.attitudeLock.lock()
            let reference = self.referenceAttitude ?? current
            self.referenceAttitude = reference
            self.attitudeLock.unlock()

            let relative = simd_inverse(reference) * current
            // With the earpiece on the right, device +Y maps to headset +X,
            // device +X to headset +Y, and device +Z to headset -Z.
            let halfTurn = Float(0.5).squareRoot()
            let landscapeSpeakerRight = simd_quatf(
                ix: halfTurn,
                iy: halfTurn,
                iz: 0,
                r: 0
            )
            let quat = landscapeSpeakerRight * relative * simd_inverse(landscapeSpeakerRight)
            let ts = UInt64(max(0.0, motion.timestamp) * 1_000_000_000.0)
            self.onPose?(quat, ts)
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
