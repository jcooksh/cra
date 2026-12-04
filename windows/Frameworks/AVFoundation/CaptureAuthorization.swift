import Dispatch
import Synchronization
import UWP
import WinSDK

public enum AVMediaType: Sendable {
    case video
    case audio

    fileprivate var capability: String {
        switch self {
        case .video: return "webcam"
        case .audio: return "microphone"
        }
    }
}

public enum AVAuthorizationStatus: Sendable {
    case notDetermined
    case restricted
    case denied
    case authorized
}

public enum AVCaptureDevice {
    public static func authorizationStatus(for mediaType: AVMediaType) -> AVAuthorizationStatus {
        // The capability check can cross COM apartments. Keep it off the window
        // thread so COM cannot dispatch window messages inside the Swift caller.
        // A failed query leaves authorization undetermined, as it does in Chromium.
        let result = Mutex<AVAuthorizationStatus>(.notDetermined)
        let complete = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            defer { complete.signal() }
            let initialized = RoInitialize(RO_INIT_MULTITHREADED)
            guard initialized >= 0 else { return }
            defer { RoUninitialize() }

            guard let capability = try? AppCapability.create(mediaType.capability),
                  let status = try? capability.checkAccess() else { return }
            result.withLock { $0 = authorizationStatus(for: status) }
        }
        complete.wait()
        return result.withLock { $0 }
    }

    private static func authorizationStatus(for status: AppCapabilityAccessStatus) -> AVAuthorizationStatus {
        switch status {
        case .allowed: return .authorized
        case .deniedByUser: return .denied
        case .deniedBySystem, .notDeclaredByApp: return .restricted
        case .userPromptRequired: return .notDetermined
        default: return .notDetermined
        }
    }
}
