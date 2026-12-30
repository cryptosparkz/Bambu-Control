import AppKit
import Observation

@MainActor @Observable
final class SoftwareUpdates {
    enum State: Equatable {
        case idle, checking, current, available(AppRelease), downloading, building, restarting, failed(String)

        var busy: Bool {
            switch self {
            case .checking, .downloading, .building, .restarting: return true
            default: return false
            }
        }
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Development" }
    static var build: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    private(set) var state: State = .idle
    private(set) var lastCheck: Date?

    func check() {
        guard !state.busy else { return }
        state = .checking
        Task {
            do {
                let release = try await ReleaseClient().latest()
                guard Self.build > 0 else { throw UpdateProblem("Open the installed app to check its version.") }
                lastCheck = .now
                state = release.isNewer(than: Self.build) ? .available(release) : .current
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func install(canRestart: @escaping @MainActor () -> Bool) {
        guard case .available(let release) = state, release.isNewer(than: Self.build), canRestart() else { return }
        state = .downloading
        Task {
            do {
                let client = try ReleaseClient()
                let source = try await client.source(for: release)
                state = .building
                let installer = try await Task.detached(priority: .userInitiated) {
                    try UpdateInstaller.prepare(source, release: release)
                }.value
                do {
                    guard canRestart() else {
                        throw UpdateProblem("A printer command is pending. Check again after it finishes.")
                    }
                    state = .restarting
                    try installer.restart()
                    NSApp.terminate(nil)
                } catch {
                    installer.discard()
                    throw error
                }
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }
}
