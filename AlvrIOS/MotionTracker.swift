
import Foundation
import CoreMotion
import simd

final class MotionTracker {
    private let manager = CMMotionManager()
    private let queue = OperationQueue()
    var onPose: ((simd_quatf, UInt64) -> Void)?

    init() {
        queue.name = "com.alvrios.motion"
        queue.qualityOfService = .userInteractive
    }

    func start(hz: Double) {
        stop()
        guard manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / max(30.0, hz)
        manager.startDeviceMotionUpdates(
            using: .xArbitraryCorrectedZVertical,
            to: queue
        ) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let q = motion.attitude.quaternion
            let quat = simd_quatf(ix: Float(q.x), iy: Float(q.y), iz: Float(q.z), r: Float(q.w))
            let ts = UInt64(max(0.0, motion.timestamp) * 1_000_000_000.0)
            self.onPose?(quat, ts)
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
