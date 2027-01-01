/// The login Keychain interaction flag is process-wide. Callers must serialize
/// access and keep the read synchronous until the previous state is restored.
enum KeychainInteraction {
    static func silently<Result>(
        isAllowed: () throws -> Bool,
        setAllowed: (Bool) throws -> Void,
        read: () throws -> Result
    ) throws -> Result {
        guard try isAllowed() else { return try read() }
        let outcome = Swift.Result<Result, Error> {
            try setAllowed(false)
            return try read()
        }
        try setAllowed(true)
        return try outcome.get()
    }
}
