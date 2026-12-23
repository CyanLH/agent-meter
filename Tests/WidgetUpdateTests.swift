import Foundation
import Testing
@testable import MeterCore

struct WidgetUpdateTests {
    @Test func onlyAnIdentifiableOlderWidgetNeedsToExit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        func widget(_ version: String, id: String = "dev.agentmeter.mac.Widget") throws -> URL {
            let contents = directory.appendingPathComponent(UUID().uuidString)
                .appendingPathComponent("AgentMeterWidget.appex/Contents")
            let binary = contents.appendingPathComponent("MacOS/AgentMeterWidget")
            try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": id, "CFBundleExecutable": binary.lastPathComponent,
                        "CFBundleVersion": version, "CFBundlePackageType": "XPC!"]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            try Data().write(to: binary)
            return binary
        }

        let current = try widget("10")
        let old = try widget("9")
        let duplicate = try widget("10")
        let different = try widget("9", id: "example.other.Widget")
        let unknown = try widget("invalid")
        #expect(WidgetUpdate.isOlderBuild(at: old, installed: current))
        #expect(!WidgetUpdate.isOlderBuild(at: current, installed: current))
        #expect(!WidgetUpdate.isOlderBuild(at: duplicate, installed: current))
        #expect(!WidgetUpdate.isOlderBuild(at: current, installed: old))
        #expect(!WidgetUpdate.isOlderBuild(at: different, installed: current))
        #expect(!WidgetUpdate.isOlderBuild(at: unknown, installed: current))
        #expect(!WidgetUpdate.isOlderBuild(at: old, installed: unknown))
        #expect(!WidgetUpdate.isOlderBuild(at: directory, installed: current))
    }
}
