import Foundation

/// SwiftPM entry point for running the offline test suite on non-Apple hosts.
@main
struct OfflineCheck {
    static func main() {
        print("Bambu Control requires macOS. Use swift test for the portable checks.")
    }
}
