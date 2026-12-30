import SwiftUI

struct FilamentList: View {
    let report: PrinterStatus
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Text(report.ams.isEmpty ? "Filament" : "AMS").fontWeight(.semibold)
                    if let active = report.activeSpool, active.isLoaded {
                        SpoolIcon(spool: active)
                        Text("\(active.label)  \(active.displayName)").lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 2)
                        if let name = active.colorName, !name.isEmpty {
                            Text(name).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } else {
                        Spacer()
                        if !report.ams.isEmpty {
                            Text("\(report.ams.count) connected").foregroundStyle(.secondary)
                        }
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.callout)
            .help(expanded ? "Hide spools" : "Show filament details")
            if expanded {
                ForEach(report.ams) { unit in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(unit.title).fontWeight(.medium)
                            Spacer()
                            if let value = unit.temperature {
                                Text(Format.temperature(value) + "C")
                            }
                            if let humidity = unit.humidity {
                                Label("\(humidity)%", systemImage: "humidity")
                            } else if let level = unit.humidityLevel {
                                Label("\(level)/5", systemImage: "humidity")
                            }
                        }.font(.caption).foregroundStyle(.secondary)
                        ForEach(unit.spools) { spool in row(spool) }
                    }
                }
                if let external = report.externalSpool { row(external) }
            }
        }
    }

    private func row(_ spool: Spool) -> some View {
        let active = report.activeSpoolID == spool.id && spool.isLoaded
        return HStack(spacing: 7) {
            SpoolIcon(spool: spool)
            Text(spool.label).fontWeight(.medium)
            Text(spool.isLoaded ? (spool.displayName.isEmpty ? "Unknown" : spool.displayName) : "Empty")
                .lineLimit(1)
            if active {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel("Active spool")
            }
            Spacer(minLength: 0)
            if spool.isLoaded {
                Text(spool.remainDetail).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .font(.callout).padding(.vertical, 4).padding(.horizontal, 6)
        .background(active ? Color.green.opacity(0.11) : Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 7))
        .help(spool.isLoaded ? spool.detailText : "Empty slot")
    }
}

private struct SpoolIcon: View {
    let spool: Spool
    private var colors: [Color] {
        guard spool.isLoaded else { return [] }
        let result = spool.colors.compactMap { Color(bambuHex: $0) }
        if result.count > 1 { return result }
        return Color(bambuHex: spool.color).map { [$0] } ?? result
    }

    var body: some View {
        let swatch = colors
        ZStack {
            Circle().fill(Color.secondary.opacity(0.18))
            if !swatch.isEmpty {
                Circle().fill(LinearGradient(colors: swatch, startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().strokeBorder(.black.opacity(0.15), lineWidth: 1)
                Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.8).padding(3)
                Circle().fill(.regularMaterial).frame(width: 6, height: 6)
                    .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 0.7))
            } else {
                Image(systemName: spool.isLoaded ? "questionmark" : "minus").font(.system(size: 9))
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel(spool.colorName ?? (swatch.isEmpty ? "No colour reported" : "#\(spool.color.prefix(6))"))
    }
}
