import Foundation
import Combine

enum VideoCodecOption: String, CaseIterable, Identifiable {
    case h264 = "H.264"
    case hevc = "HEVC (H.265)"
    var id: String { rawValue }
}

final class AlvrSettings: ObservableObject {
    private enum Keys {
        static let pcIP = "alvr.pc_ip"
        static let controlPort = "alvr.control_port"
        static let streamPort = "alvr.stream_port"
        static let codec = "alvr.codec"
        static let k1 = "alvr.k1"
        static let k2 = "alvr.k2"
        static let eyeOffset = "alvr.eye_offset"
        static let motionHz = "alvr.motion_hz"
    }

    @Published var pcIP: String {
        didSet { UserDefaults.standard.set(pcIP, forKey: Keys.pcIP) }
    }
    @Published var controlPort: Int {
        didSet { UserDefaults.standard.set(controlPort, forKey: Keys.controlPort) }
    }
    @Published var streamPort: Int {
        didSet { UserDefaults.standard.set(streamPort, forKey: Keys.streamPort) }
    }
    @Published var codec: VideoCodecOption {
        didSet { UserDefaults.standard.set(codec.rawValue, forKey: Keys.codec) }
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

    init() {
        let ud = UserDefaults.standard
        self.pcIP = ud.string(forKey: Keys.pcIP) ?? "192.168.1.50"
        self.controlPort = ud.object(forKey: Keys.controlPort) as? Int ?? 9943
        self.streamPort = ud.object(forKey: Keys.streamPort) as? Int ?? 9944
        if let raw = ud.string(forKey: Keys.codec), let c = VideoCodecOption(rawValue: raw) {
            self.codec = c
        } else {
            self.codec = .h264
        }
        self.k1 = ud.object(forKey: Keys.k1) as? Float ?? 0.18
        self.k2 = ud.object(forKey: Keys.k2) as? Float ?? 0.04
        self.eyeOffset = ud.object(forKey: Keys.eyeOffset) as? Float ?? 0.0
        self.motionHz = ud.object(forKey: Keys.motionHz) as? Double ?? 120.0
    }

    var isValidIP: Bool {
        let parts = pcIP.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let n = Int(part), (0...255).contains(n) else { return false }
            return String(n) == part || part == "0"
        }
    }

    var isValidControlPort: Bool {
        (1...65535).contains(controlPort)
    }
}
