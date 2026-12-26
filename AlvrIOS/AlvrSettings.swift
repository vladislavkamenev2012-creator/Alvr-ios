import Foundation
import Combine

enum AlvrConnectionMode: String, CaseIterable, Identifiable {
    case wifi
    case usbCable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wifi:
            return "Wi-Fi"
        case .usbCable:
            return "USB-кабель"
        }
    }
}

final class AlvrSettings: ObservableObject {
    private enum Keys {
        static let pcIP = "alvr.pc_ip"
        static let connectionMode = "alvr.connection_mode"
        static let k1 = "alvr.k1"
        static let k2 = "alvr.k2"
        static let eyeOffset = "alvr.eye_offset"
        static let motionHz = "alvr.motion_hz"
        static let headHeight = "alvr.head_height"
        static let handTrackingEnabled = "alvr.hand_tracking_enabled"
        static let invertPitch = "alvr.invert_pitch"
        static let invertYaw = "alvr.invert_yaw"
        static let invertRoll = "alvr.invert_roll"
    }

    @Published var pcIP: String {
        didSet { UserDefaults.standard.set(pcIP, forKey: Keys.pcIP) }
    }
    @Published var connectionMode: AlvrConnectionMode {
        didSet { UserDefaults.standard.set(connectionMode.rawValue, forKey: Keys.connectionMode) }
    }
    @Published var k1: Float {
        didSet { UserDefaults.standard.set(k1, forKey: Keys.k1) }
    }
    @Published var k2: Float {
        didSet { UserDefaults.standard.set(k2, forKey: Keys.k2) }
    }
    @Published var eyeOffset: Float {
        didSet { UserDefaults.standard.set(eyeOffset, forKey: Keys.eyeOffset) }
    }
    @Published var motionHz: Double {
        didSet { UserDefaults.standard.set(motionHz, forKey: Keys.motionHz) }
    }
    @Published var headHeight: Float {
        didSet { UserDefaults.standard.set(headHeight, forKey: Keys.headHeight) }
    }
    @Published var handTrackingEnabled: Bool {
        didSet { UserDefaults.standard.set(handTrackingEnabled, forKey: Keys.handTrackingEnabled) }
    }
    @Published var invertPitch: Bool {
        didSet { UserDefaults.standard.set(invertPitch, forKey: Keys.invertPitch) }
    }
    @Published var invertYaw: Bool {
        didSet { UserDefaults.standard.set(invertYaw, forKey: Keys.invertYaw) }
    }
    @Published var invertRoll: Bool {
        didSet { UserDefaults.standard.set(invertRoll, forKey: Keys.invertRoll) }
    }

    init() {
        let ud = UserDefaults.standard
        self.pcIP = ud.string(forKey: Keys.pcIP) ?? "192.168.1.50"
        self.connectionMode = ud.string(forKey: Keys.connectionMode)
            .flatMap(AlvrConnectionMode.init(rawValue:)) ?? .wifi
        self.k1 = ud.object(forKey: Keys.k1) as? Float ?? 0.18
        self.k2 = ud.object(forKey: Keys.k2) as? Float ?? 0.04
        self.eyeOffset = ud.object(forKey: Keys.eyeOffset) as? Float ?? 0.0
        self.motionHz = ud.object(forKey: Keys.motionHz) as? Double ?? 120.0
        self.headHeight = min(max(ud.object(forKey: Keys.headHeight) as? Float ?? 1.65, 0.5), 2.5)
        self.handTrackingEnabled = ud.object(forKey: Keys.handTrackingEnabled) as? Bool ?? true
        self.invertPitch = ud.object(forKey: Keys.invertPitch) as? Bool ?? true
        self.invertYaw = ud.object(forKey: Keys.invertYaw) as? Bool ?? false
        self.invertRoll = ud.object(forKey: Keys.invertRoll) as? Bool ?? true
    }

    var isValidIP: Bool {
        let parts = pcIP.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let n = Int(part), (0...255).contains(n) else { return false }
            return String(n) == part || part == "0"
        }
    }

}
