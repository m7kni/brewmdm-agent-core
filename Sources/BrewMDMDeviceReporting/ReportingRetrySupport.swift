import BrewMDMDeviceProof
import Foundation

extension DeviceSessionAcquiring {
    func acquireReportingSession() async throws(DeviceSessionAcquisitionError) -> DeviceSessionCredential {
        do {
            return try await acquireSession()
        } catch let error as DeviceSessionAcquisitionError {
            throw error
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw Task.isCancelled ? .cancelled : .terminal
        }
    }
}

struct ReportingRetrySleeper: Sendable {
    enum Failure: Error, Equatable {
        case cancelled
        case failed
    }

    let policy: ReportingRetryPolicy
    let sleep: @Sendable (TimeInterval) async throws -> Void

    func sleepBeforeRetry(ordinal: Int, retryAfter: String?) async throws(Failure) {
        try await sleepForBackoff(policy.delay(forRetryOrdinal: ordinal, retryAfter: retryAfter))
    }

    func sleepBeforeSessionRetry(ordinal: Int, retryAfter: DeviceSessionRetryAfter?) async throws(Failure) {
        try await sleepForBackoff(policy.delay(forRetryOrdinal: ordinal, deviceSessionRetryAfter: retryAfter))
    }

    private func sleepForBackoff(_ delay: TimeInterval) async throws(Failure) {
        do {
            try await sleep(delay)
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw Task.isCancelled ? .cancelled : .failed
        }
    }
}
