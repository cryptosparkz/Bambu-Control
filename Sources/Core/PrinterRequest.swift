import Foundation

/// Only explicit, firmware-supported actions can produce control payloads. Nothing
/// accepts arbitrary G-code, topics, default targets or multi-printer requests.
enum PrinterRequest {
    /// The firmware takes one LED node per payload. Prepare the entire request
    /// before publishing anything. Every payload goes to the same connection.
    static func encode(_ action: PrinterAction, for status: PrinterStatus, sequence: Int) -> [Data]? {
        guard action.allowed(by: status) else { return nil }
        var section = "print"
        var commands: [[String: Any]] = []
        switch action {
        case .pause: commands.append(["command": "pause"])
        case .resume: commands.append(["command": "resume"])
        case .stop: commands.append(["command": "stop"])
        case .speed(let level): commands.append(["command": "print_speed", "param": String(level.rawValue)])
        case .lights(let lights):
            section = "system"
            if lights.primary == lights.isOn {
                commands.append(light(node: "chamber_light", on: lights.desired))
            }
            if lights.secondary == lights.isOn {
                commands.append(light(node: "chamber_light2", on: lights.desired))
            }
        }
        guard !commands.isEmpty else { return nil }
        return try? commands.enumerated().map { index, command in
            var body = command
            body["sequence_id"] = String(sequence + index)
            return try JSONSerialization.data(withJSONObject: [section: body])
        }
    }

    private static func light(node: String, on: Bool) -> [String: Any] {
        ["command": "ledctrl", "led_node": node, "led_mode": on ? "on" : "off",
         "led_on_time": 500, "led_off_time": 500, "loop_times": 1, "interval_time": 1000]
    }
}
