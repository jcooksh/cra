import UWP
import WinSDK

func checkCaptureAccess() throws -> [(Bool, String)] {
    let initialized = RoInitialize(RO_INIT_SINGLETHREADED)
    let changedMode = HRESULT(bitPattern: 0x80010106)
    guard initialized >= 0 || initialized == changedMode else {
        return [(false, "could not initialize WinRT for capture authorization (\(initialized))")]
    }
    defer { if initialized >= 0 { RoUninitialize() } }

    func nativeStatus(_ name: String) -> PermissionAsk.DeviceAccess {
        guard let capability = try? AppCapability.create(name),
              let status = try? capability.checkAccess() else { return .notAsked }
        switch status {
        case .allowed: return .allowed
        case .deniedByUser: return .denied
        case .deniedBySystem, .notDeclaredByApp: return .restricted
        case .userPromptRequired: return .notAsked
        default: return .notAsked
        }
    }

    let camera = CaptureAccess.camera
    let microphone = CaptureAccess.microphone
    let cameraExpected = nativeStatus("webcam")
    let microphoneExpected = nativeStatus("microphone")
    let line = PermissionAsk.requestLine(origin: "https://example.invalid", kinds: 3, tab: nil, shown: true,
                                         waits: false, camera: camera, microphone: microphone)
    return [
        (camera == cameraExpected, "original camera authorization matches Windows: \(camera.rawValue)"),
        (microphone == microphoneExpected, "original microphone authorization matches Windows: \(microphone.rawValue)"),
        (line.contains("Windows camera: \(camera.rawValue), microphone: \(microphone.rawValue)"),
         "original permission log names Windows and reports both authorization states"),
    ]
}
