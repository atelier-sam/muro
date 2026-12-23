// MonitorEngineTests — accueille les tests migrés du watchdog en P1.
import Testing
@testable import MonitorEngine

@Test func monitorEngineScaffold() {
    #expect(MonitorEngine.version == "0.1.0")
}
