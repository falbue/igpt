#if canImport(ActivityKit)
import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct GenerationActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let started: Date
    }
    let id: UUID
}
#endif
