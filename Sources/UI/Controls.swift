import SwiftUI

/// One switch per printer, available even when the card is collapsed.
struct ChamberLightButton: View {
    let node: PrinterNode
    let lights: ChamberLights
    let target: Target

    private var hint: String {
        let single = node.slot == .a1Mini ? "the light" : "the chamber light"
        let name = lights.hasBoth ? "both chamber lights" : single
        return "Turn \(lights.desired ? "on" : "off") \(name) on \(node.slot.rawValue)"
    }

    var body: some View {
        Button {
            node.request(.lights(lights), target: target)
        } label: {
            HStack(spacing: 4) {
                if case .lights? = node.pending {
                    ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                } else {
                    Image(systemName: lights.isOn ? "lightbulb.fill" : "lightbulb")
                        .foregroundStyle(lights.isOn ? Color.orange : Color.secondary)
                        .frame(width: 14)
                }
                Text("Light").fontWeight(.medium)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
        .disabled(node.pending != nil)
        .help(hint)
        .accessibilityLabel(hint)
        .accessibilityValue(lights.isOn ? "On" : "Off")
    }
}

/// Available only by opening the progress row’s context menu.
struct SpeedMenu: View {
    let node: PrinterNode
    let report: PrinterStatus
    let target: Target

    var body: some View {
        Menu("Change print speed") {
            ForEach(SpeedLevel.allCases) { level in
                let action = PrinterAction.speed(level)
                Button(level.title) { node.request(action, target: target) }
                    .disabled(node.pending != nil || !action.allowed(by: report, cloud: node.cloud))
            }
        }
    }
}

struct ControlRow: View {
    let node: PrinterNode
    let report: PrinterStatus
    let target: Target

    var body: some View {
        HStack(spacing: 6) {
            command("Pause", symbol: "pause.fill", action: .pause)
            command("Resume", symbol: "play.fill", action: .resume)
            command("Stop", symbol: "stop.fill", action: .stop)
            Spacer(minLength: 0)
        }
        .disabled(node.pending != nil)
        .controlSize(.small)
        .buttonStyle(.bordered)
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
    }

    @ViewBuilder private func command(_ text: String, symbol: String, action: PrinterAction) -> some View {
        if action.allowed(by: report, cloud: node.cloud) {
            Button { node.request(action, target: target) } label: {
                Label(text, systemImage: symbol)
                    .foregroundStyle(action == .stop ? Color.red : Color.primary)
            }
            .accessibilityLabel("\(text) on \(node.slot.rawValue)")
        }
    }
}
