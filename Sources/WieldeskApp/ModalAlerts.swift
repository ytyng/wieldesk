import Foundation

/// For a body with a modal alert. Within a block of the main queue, or a task
/// of the main actor, the queue would stand still until the alert is answered,
/// and with it every session.
@MainActor
func runModally(_ body: @escaping @MainActor () -> Void) {
    RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated(body) }
}
