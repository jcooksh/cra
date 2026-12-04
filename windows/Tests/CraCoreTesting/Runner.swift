import Foundation
import Testing
@_exported import CoreGraphics

extension Bundle {
    static let module: Bundle = {
        guard let directory = Bundle.main.executableURL?.deletingLastPathComponent(),
              let bundle = Bundle(url: directory.appendingPathComponent("CraCore_CraCoreTests.resources", isDirectory: true))
        else {
            fatalError("Could not open the adjacent CraCore_CraCoreTests.resources bundle.")
        }
        return bundle
    }()
}

@main
struct CraCoreTestRunner {
    static func main() async {
        await Testing.__swiftPMEntryPoint() as Never
    }
}
