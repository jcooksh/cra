import CraPowerNative
import Foundation
@testable import IOKitPowerSources

@main
private enum PowerSourceCompatibilityChecks {
    @MainActor
    static func main() async {
        let args = CommandLine.arguments
        let destination = args.firstIndex(of: "--result").flatMap { index in
            args.indices.contains(index + 1) ? URL(fileURLWithPath: args[index + 1]) : nil
        }
        var lines: [String] = []
        func note(_ message: String) {
            lines.append(message)
            print(message)
            if let destination {
                do {
                    try (lines.joined(separator: "\n") + "\n").write(to: destination, atomically: true, encoding: .utf8)
                } catch {
                    print("FAIL writing the test receipt: \(error)")
                    exit(1)
                }
            }
        }
        func require(_ passes: Bool, _ message: String) {
            note((passes ? "PASS " : "FAIL ") + message)
            if !passes { exit(1) }
        }
        func describe(_ source: Int32) -> String {
            switch source {
            case Int32(CraPowerAC): return "AC"
            case Int32(CraPowerBattery): return "battery"
            case Int32(CraPowerUPS): return "UPS"
            default: return "unknown"
            }
        }

        let service = PowerSource.shared
        service.start()
        var current = craPowerSourceStatus()
        require(service.onBattery == (current == Int32(CraPowerBattery)),
                "original Swift service reflects GetSystemPowerStatus (\(describe(current)))")

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while WindowsPowerNotification.count == 0 && clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let observed = WindowsPowerNotification.source
        require(WindowsPowerNotification.count > 0 && observed != Int32(CraPowerUnknown),
                "Windows delivered its initial AC/DC notification (\(describe(observed))) through the subscribed main source")

        service.force(true)
        require(service.onBattery, "original DEBUG override enables battery state")
        service.force(false)
        require(!service.onBattery, "original DEBUG override disables battery state")
        service.force(nil)
        current = craPowerSourceStatus()
        require(service.onBattery == (current == Int32(CraPowerBattery)),
                "clearing the DEBUG override restores the actual Windows power state (\(describe(current)))")
        note("PASS framework integration finished")
    }
}
