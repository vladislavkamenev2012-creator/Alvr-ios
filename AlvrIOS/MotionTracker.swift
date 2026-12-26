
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

    func start(hz: Double, invertPitch: Bool, invertYaw: Bool, invertRoll: Bool) {
        stop()
        guard manager.isDeviceMotionAvailable else { return }
        attitudeLock.lock()
        referenceAttitude = nil
        self.invertPitch = invertPitch
        self.invertYaw = invertYaw
        self.invertRoll = invertRoll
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
            let invertPitch = self.invertPitch
            let invertYaw = self.invertYaw
            let invertRoll = self.invertRoll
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
            let headsetRotation = landscapeSpeakerRight * relative * simd_inverse(landscapeSpeakerRight)
            let quat = simd_quatf(
                ix: invertPitch ? -headsetRotation.vector.x : headsetRotation.vector.x,
                iy: invertYaw ? -headsetRotation.vector.y : headsetRotation.vector.y,
                iz: invertRoll ? -headsetRotation.vector.z : headsetRotation.vector.z,
                r: headsetRotation.vector.w
            )
            let ts = UInt64(max(0.0, motion.timestamp) * 1_000_000_000.0)
            self.onPose?(quat, ts)
        }
    }

    private var invertPitch = true
    private var invertYaw = false
    private var invertRoll = true

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
