import ARKit
import Foundation
import simd

final class MotionTracker: NSObject, ARSessionDelegate {
    private let session = ARSession()
    private let queue = DispatchQueue(label: "com.alvrios.arkit", qos: .userInteractive)
    private let poseLock = NSLock()
    private var referenceTransform: simd_float4x4?
    private var frameInterval = 0.0
    private var lastFrameTimestamp = 0.0
    private var invertPitch = true
    private var invertYaw = false
    private var invertRoll = true
    private var headHeight: Float = 1.65
    var onPose: ((simd_quatf, SIMD3<Float>, UInt64) -> Void)?
    var onError: ((String) -> Void)?

    override init() {
        super.init()
        session.delegate = self
        session.delegateQueue = queue
    }

    @discardableResult
    func start(
        hz: Double,
        headHeight: Float,
        invertPitch: Bool,
        invertYaw: Bool,
        invertRoll: Bool
    ) -> Bool {
        stop()
        guard ARWorldTrackingConfiguration.isSupported else {
            onError?("Это устройство не поддерживает позиционный трекинг ARKit")
            return false
        }

        poseLock.lock()
        referenceTransform = nil
        frameInterval = 1.0 / max(30.0, hz)
        lastFrameTimestamp = 0
        self.invertPitch = invertPitch
        self.invertYaw = invertYaw
        self.invertRoll = invertRoll
        self.headHeight = min(max(headHeight, 0.5), 2.5)
        poseLock.unlock()

        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = []
        configuration.environmentTexturing = .none
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        return true
    }

    func stop() {
        session.pause()
        poseLock.lock()
        referenceTransform = nil
        poseLock.unlock()
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard case .normal = frame.camera.trackingState else { return }

        let currentTransform = frame.camera.transform
        poseLock.lock()
        guard frame.timestamp - lastFrameTimestamp >= frameInterval else {
            poseLock.unlock()
            return
        }
        lastFrameTimestamp = frame.timestamp
        let reference = referenceTransform ?? currentTransform
        referenceTransform = reference
        let invertPitch = self.invertPitch
        let invertYaw = self.invertYaw
        let invertRoll = self.invertRoll
        let headHeight = self.headHeight
        poseLock.unlock()

        let relativeTransform = simd_inverse(reference) * currentTransform
        let rotationMatrix = simd_float3x3(
            columns: (
                SIMD3<Float>(
                    relativeTransform.columns.0.x,
                    relativeTransform.columns.0.y,
                    relativeTransform.columns.0.z
                ),
                SIMD3<Float>(
                    relativeTransform.columns.1.x,
                    relativeTransform.columns.1.y,
                    relativeTransform.columns.1.z
                ),
                SIMD3<Float>(
                    relativeTransform.columns.2.x,
                    relativeTransform.columns.2.y,
                    relativeTransform.columns.2.z
                )
            )
        )
        let relativeRotation = simd_quatf(rotationMatrix)

        // With the earpiece on the right, device +Y maps to headset +X,
        // device +X to headset +Y, and device +Z to headset -Z.
        let halfTurn = Float(0.5).squareRoot()
        let landscapeSpeakerRight = simd_quatf(
            ix: halfTurn,
            iy: halfTurn,
            iz: 0,
            r: 0
        )
        let headsetRotation =
            landscapeSpeakerRight * relativeRotation * simd_inverse(landscapeSpeakerRight)
        let orientation = simd_quatf(
            ix: invertPitch ? -headsetRotation.vector.x : headsetRotation.vector.x,
            iy: invertYaw ? -headsetRotation.vector.y : headsetRotation.vector.y,
            iz: invertRoll ? -headsetRotation.vector.z : headsetRotation.vector.z,
            r: headsetRotation.vector.w
        )

        let cameraPosition = SIMD3<Float>(
            relativeTransform.columns.3.x,
            relativeTransform.columns.3.y,
            relativeTransform.columns.3.z
        )
        var headsetPosition = simd_act(landscapeSpeakerRight, cameraPosition)
        headsetPosition.y += headHeight
        let timestampNs = UInt64(max(0, frame.timestamp) * 1_000_000_000)
        onPose?(orientation, headsetPosition, timestampNs)
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        onError?("Ошибка ARKit: \(error.localizedDescription)")
    }

    func sessionWasInterrupted(_ session: ARSession) {
        onError?("ARKit приостановлен; освободите заднюю камеру")
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        poseLock.lock()
        referenceTransform = nil
        poseLock.unlock()
        session.run(ARWorldTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
    }
}
