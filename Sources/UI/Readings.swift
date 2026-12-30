import SwiftUI

extension PrinterStatus {
    var statusColor: Color {
        if hasAlert { return .red }
        if heating { return .blue }
        switch state {
        case .preparing: return .blue
        case .printing, .finished: return .green
        case .paused: return .orange
        case .unknown: return .gray
        case .idle: return .white
        case .failed: return canceled ? .white : .red
        }
    }
}

struct StateBadge: View {
    let status: PrinterStatus
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(status.statusColor)
                .overlay(Circle().stroke(.black.opacity(0.18), lineWidth: 0.6))
                .frame(width: 8, height: 8)
            Text(status.headline.uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(0.45)
                .lineLimit(1).foregroundStyle(.secondary)
        }
    }
}

/// Shared by the dashboard and the live pairing status for a single printer.
struct ProgressLabel: View {
    let report: PrinterStatus

    var body: some View {
        HStack(spacing: 7) {
            if report.hasProgress {
                Text("\(report.progress)%")
                    .fontWeight(.semibold)
                    .contentTransition(.numericText())
                    .accessibilityLabel("Progress \(report.progress) percent")
            }
            if let end = report.estimatedEnd {
                Text("Finishes \(Format.finish(end))")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .help("Estimated finish time")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.85).monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

struct PrintProgress: View {
    let report: PrinterStatus
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 7) {
            if report.hasProgress {
                HStack(spacing: 10) {
                    GeometryReader { proxy in
                        Capsule().fill(.primary.opacity(0.09))
                            .overlay(alignment: .leading) {
                                Capsule().fill(report.statusColor.gradient)
                                    .frame(width: proxy.size.width * CGFloat(report.progress) / 100)
                                    .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: report.progress)
                            }
                    }.frame(height: 7)
                    ProgressLabel(report: report)
                        .font(.system(size: 15, design: .rounded))
                        .layoutPriority(1)
                }
            } else if report.estimatedEnd != nil {
                ProgressLabel(report: report).frame(maxWidth: .infinity, alignment: .leading)
            }

            if compact {
                HStack {
                    if report.hasLayer { Text("Layer \(report.layerText)") }
                    Spacer()
                    if report.hasRemainingTime { Text("\(Format.duration(minutes: report.remainingMinutes)) left") }
                }
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top, spacing: 4) {
                    Reading(title: "Layer", value: report.layerText)
                    Reading(title: "Remaining", value: report.hasRemainingTime ? Format.duration(minutes: report.remainingMinutes) : "—")
                    if let start = report.startedAt {
                        TimelineView(.periodic(from: .now, by: 60)) { clock in
                            Reading(title: "Elapsed",
                                    value: Format.duration(minutes: max(0, Int(clock.date.timeIntervalSince(start) / 60))))
                        }
                        .help("Time since the reported start")
                    }
                }
                if let stage = report.stageText, report.stageID != 0, stage != report.headline {
                    Text(stage).font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct Reading: View {
    let title: String
    let value: String
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                if selected { Circle().fill(.green).frame(width: 5, height: 5) }
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit()
                .lineLimit(2).minimumScaleFactor(0.84)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Sensors: View {
    let report: PrinterStatus
    let slot: Slot

    private var model: PrinterModel? { PrinterModel.find(code: slot.code) }
    private var dual: Bool { model?.nozzleCount == 2 }

    private func degrees(_ current: Double?, _ target: Double?) -> String {
        guard let current else { return "—" }
        let reading = Format.temperature(current)
        guard let target else { return reading + "C" }
        return reading + " / " + Format.temperature(target) + "C"
    }

    private func temperature(_ value: Temperature?) -> String {
        degrees(value?.current, value?.hasTarget == true ? value?.target : nil)
    }

    private func diameter(_ mm: Double?) -> String {
        guard let mm else { return "—" }
        return mm.formatted(.number.precision(.fractionLength(0...2))) + " mm"
    }

    private var nozzleText: String? {
        if dual, report.leftNozzleDiameter != nil || report.rightNozzleDiameter != nil {
            return "L \(diameter(report.leftNozzleDiameter))   R \(diameter(report.rightNozzleDiameter))"
        }
        return report.nozzleDiameter.map { diameter($0) }
    }

    var body: some View {
        VStack(spacing: 9) {
            HStack(alignment: .top, spacing: 4) {
                if dual {
                    Reading(title: "Left", value: temperature(report.secondNozzle), selected: report.leftNozzleInUse == true)
                }
                Reading(title: dual ? "Right" : "Nozzle", value: temperature(report.hasNozzle ? report.nozzle : nil),
                        selected: dual && report.leftNozzleInUse == false)
                Reading(title: "Bed", value: temperature(report.hasBed ? report.bed : nil))
                if model?.hasChamberSensor == true {
                    Reading(title: "Chamber", value: degrees(report.chamber, report.chamberTarget))
                }
            }
            .help("Current / target · A target of 0°C means the heater is off")
            if let nozzleText {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.to.line")
                    Text(nozzleText).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 9)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }
}
