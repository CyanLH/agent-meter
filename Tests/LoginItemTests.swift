import Testing
import ServiceManagement
@testable import MeterCore

@MainActor
private final class FakeLoginItemService: LoginItemService {
    enum Failure: Error { case rejected }

    var status: SMAppService.Status
    var registerCalls = 0
    var unregisterCalls = 0
    var registerError = false
    var unregisterError = false
    var registerResult: SMAppService.Status = .enabled
    var unregisterResult: SMAppService.Status = .notRegistered

    init(_ status: SMAppService.Status = .notRegistered) {
        self.status = status
    }

    func register() throws {
        registerCalls += 1
        if registerError { throw Failure.rejected }
        status = registerResult
    }

    func unregister() throws {
        unregisterCalls += 1
        if unregisterError { throw Failure.rejected }
        status = unregisterResult
    }
}

@Suite @MainActor
struct LoginItemTests {
    @Test func initializationOnlyReadsStatus() {
        let service = FakeLoginItemService(.enabled)
        let item = LoginItem(service: service)
        #expect(item.isEnabled)
        #expect(!item.requiresApproval)
        #expect(item.notice == nil)
        #expect(service.registerCalls == 0)
        #expect(service.unregisterCalls == 0)
    }

    @Test func registersAndUnregisters() {
        let service = FakeLoginItemService()
        let item = LoginItem(service: service)
        item.setEnabled(true)
        #expect(item.isEnabled)
        #expect(item.notice == nil)
        #expect(service.registerCalls == 1)
        item.setEnabled(false)
        #expect(!item.isEnabled)
        #expect(item.notice == nil)
        #expect(service.unregisterCalls == 1)
    }

    @Test func refreshReflectsExternalChanges() {
        let service = FakeLoginItemService()
        let item = LoginItem(service: service)
        service.status = .enabled
        #expect(!item.isEnabled)
        item.refresh()
        #expect(item.isEnabled)
        service.status = .notRegistered
        item.refresh()
        #expect(!item.isEnabled)
        #expect(service.registerCalls == 0)
        #expect(service.unregisterCalls == 0)
    }

    @Test func avoidsDuplicateCallsIncludingExternalChanges() {
        let service = FakeLoginItemService()
        let item = LoginItem(service: service)
        item.setEnabled(false)
        item.setEnabled(true)
        item.setEnabled(true)
        #expect(service.registerCalls == 1)
        #expect(service.unregisterCalls == 0)
        service.status = .notRegistered
        item.setEnabled(false)
        #expect(!item.isEnabled)
        #expect(service.unregisterCalls == 0)
        service.status = .enabled
        item.setEnabled(true)
        #expect(item.isEnabled)
        #expect(service.registerCalls == 1)
    }

    @Test func errorsShowActualStateAndNotice() {
        let service = FakeLoginItemService()
        service.registerError = true
        let item = LoginItem(service: service)
        item.setEnabled(true)
        #expect(!item.isEnabled)
        #expect(item.notice != nil)
        service.status = .enabled
        service.unregisterError = true
        item.setEnabled(false)
        #expect(item.isEnabled)
        #expect(item.notice != nil)
        item.refresh()
        #expect(item.notice == nil)
    }

    @Test func successfulCallDoesNotOverrideTheSystemStatus() {
        let service = FakeLoginItemService()
        let item = LoginItem(service: service)
        service.registerResult = .notRegistered
        item.setEnabled(true)
        #expect(!item.isEnabled)
        #expect(item.notice != nil)

        service.status = .enabled
        service.unregisterResult = .enabled
        item.setEnabled(false)
        #expect(item.isEnabled)
        #expect(item.notice != nil)
        service.unregisterResult = .notRegistered
        item.setEnabled(false)
        #expect(!item.isEnabled)
        #expect(item.notice == nil)
    }

    @Test func pendingApprovalRemainsOffAndDoesNotRetry() {
        let service = FakeLoginItemService()
        service.registerResult = .requiresApproval
        let item = LoginItem(service: service)
        item.setEnabled(true)
        #expect(!item.isEnabled)
        #expect(item.requiresApproval)
        #expect(item.notice == nil)
        item.setEnabled(true)
        item.setEnabled(false)
        #expect(service.registerCalls == 1)
        #expect(service.unregisterCalls == 0)
        service.status = .enabled
        item.refresh()
        #expect(item.isEnabled)
        #expect(!item.requiresApproval)
    }

    @Test func notFoundIsOffAndRegistrationFailureIsReported() {
        let service = FakeLoginItemService(.notFound)
        service.registerError = true
        let item = LoginItem(service: service)
        #expect(!item.isEnabled)
        #expect(!item.requiresApproval)
        item.setEnabled(false)
        #expect(service.unregisterCalls == 0)
        item.setEnabled(true)
        #expect(service.registerCalls == 1)
        #expect(!item.isEnabled)
        #expect(item.notice != nil)
    }
}
