import SwiftUI
import QuickShareCore
import UniformTypeIdentifiers

struct SendFilesView: View {
    @ObservedObject var manager: QuickShareManager
    @State private var isDropTargeted = false
    @State private var showHotspotConfig = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Top Glass Header + Receiver & Launch at Login Controls
            LiquidGlassCard(cornerRadius: 18, tint: manager.isHotspotModeActive ? .cyan : (manager.isListening ? .green : .gray)) {
                HStack(spacing: 12) {
                    PulsingStatusOrb(
                        isActive: manager.isListening,
                        color: manager.isHotspotModeActive ? .cyan : .green
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quick Share")
                            .font(.title3.weight(.semibold))
                        Text(manager.isHotspotModeActive
                             ? "Hotspot Mode • Auto-Revert On"
                             : (manager.isListening ? "Visible to Galaxy Z Fold 5" : "Receiver Paused"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Visible", isOn: Binding(
                        get: { manager.isListening },
                        set: { manager.toggleListening($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(12)
            }

            // Action Toolbar
            HStack {
                Button("Choose Files…") {
                    pickFiles()
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: false))

                Spacer()

                Toggle("Launch at Login", isOn: Binding(
                    get: { manager.launchAtLogin },
                    set: { manager.setLaunchAtLogin($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            // Glass Drop Zone / File List
            LiquidGlassCard(cornerRadius: 18, tint: isDropTargeted ? .blue : .clear) {
                Group {
                    if manager.filesToSend.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 30, weight: .light))
                                .foregroundStyle(isDropTargeted ? .blue : .secondary)
                            Text("Drop files here or click Choose Files")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text("Zero compression • Original quality")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 108)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(manager.filesToSend.count) FILE(S) READY")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Clear") {
                                    manager.filesToSend = []
                                }
                                .buttonStyle(.plain)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            }
                            ForEach(manager.filesToSend.prefix(5), id: \.self) { url in
                                HStack(spacing: 8) {
                                    Image(systemName: "doc.fill")
                                        .foregroundStyle(.blue)
                                    Text(url.lastPathComponent)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .font(.callout)
                            }
                            if manager.filesToSend.count > 5 {
                                Text("+ \(manager.filesToSend.count - 5) more")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        Task { @MainActor in
                            var updated = manager.filesToSend
                            if !updated.contains(url) {
                                updated.append(url)
                                manager.queueFilesToSend(updated)
                            }
                        }
                    }
                }
                return true
            }

            // Discovered Devices Radar Section
            HStack {
                Text("NEARBY DEVICES")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    manager.refreshPeers()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .padding(6)
                        .background(Circle().fill(.thinMaterial))
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }

            LiquidGlassCard(cornerRadius: 18) {
                if manager.discoveredPeers.isEmpty {
                    VStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .strokeBorder(.blue.opacity(0.18), lineWidth: 1)
                                .frame(width: 64, height: 64)
                            Circle()
                                .strokeBorder(.blue.opacity(0.32), lineWidth: 1)
                                .frame(width: 42, height: 42)
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text("Searching for Quick Share devices…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .padding(12)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(manager.discoveredPeers) { peer in
                                Button {
                                    manager.sendQueuedFiles(to: peer)
                                } label: {
                                    VStack(spacing: 8) {
                                        ZStack(alignment: .bottomTrailing) {
                                            Circle()
                                                .fill(
                                                    LinearGradient(
                                                        colors: [
                                                            Color(red: 0.65, green: 0.61, blue: 1.0),
                                                            Color(red: 0.55, green: 0.78, blue: 0.99)
                                                        ],
                                                        startPoint: .bottomLeading,
                                                        endPoint: .topTrailing
                                                    )
                                                )
                                                .frame(width: 64, height: 64)
                                                .overlay(
                                                    Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1)
                                                )
                                                .overlay {
                                                    Text(String(peer.name.prefix(1)).uppercased())
                                                        .font(.system(size: 28, weight: .regular, design: .rounded))
                                                        .foregroundStyle(.white)
                                                }
                                                .shadow(color: Color(red: 0.55, green: 0.70, blue: 1.0).opacity(0.35), radius: 8, x: 0, y: 4)

                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(Color(white: 0.25))
                                                .frame(width: 24, height: 24)
                                                .overlay {
                                                    Image(systemName: iconName(for: peer.deviceType))
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(.white)
                                                }
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                        .strokeBorder(.white.opacity(0.2), lineWidth: 0.75)
                                                )
                                                .offset(x: 4, y: 3)
                                        }

                                        Text(peer.name)
                                            .font(.callout.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                            .frame(width: 90)
                                    }
                                    .padding(.vertical, 6)
                                }
                                .buttonStyle(.plain)
                                .opacity(manager.filesToSend.isEmpty ? 0.55 : 1.0)
                                .disabled(manager.filesToSend.isEmpty)
                            }
                        }
                        .padding(14)
                    }
                    .frame(maxHeight: 155)
                }
            }

            // Status / Progress / PIN
            if let status = manager.sendStatus {
                LiquidGlassCard(cornerRadius: 14, tint: .blue) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(status)
                                .font(.callout.weight(.medium))
                            Spacer()
                            if let pin = manager.sendPinCode {
                                Text("PIN \(pin)")
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(.blue.opacity(0.2)))
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.4), lineWidth: 0.75))
                            }
                        }
                        if let progress = manager.sendProgress {
                            ProgressView(value: progress)
                                .tint(.blue)
                        }
                    }
                    .padding(12)
                }
            }

            if let error = manager.sendError {
                LiquidGlassCard(cornerRadius: 12, tint: .red) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(error)
                            .font(.caption)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // Cafe Hotspot Mode + Auto-Revert
            LiquidGlassCard(cornerRadius: 16, tint: manager.isHotspotModeActive ? .cyan : .clear) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if manager.isHotspotModeActive {
                            Button {
                                manager.revertFromHotspotMode()
                            } label: {
                                Label("Revert to Regular Wi-Fi", systemImage: "wifi")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: .cyan))
                        } else {
                            Button {
                                if manager.hotspotSSID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                        showHotspotConfig = true
                                    }
                                } else {
                                    manager.connectToHotspotMode()
                                }
                            } label: {
                                Label("Cafe Hotspot Mode", systemImage: "personalhotspot")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: false))
                        }

                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                showHotspotConfig.toggle()
                            }
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .padding(8)
                                .background(Circle().fill(.thinMaterial))
                                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                    }

                    if let hStatus = manager.hotspotStatus {
                        Text(hStatus)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if showHotspotConfig {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Phone Hotspot SSID", text: $manager.hotspotSSID)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            SecureField("Hotspot Password", text: $manager.hotspotPassword)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            TextField("Regular Wi-Fi SSID (optional)", text: $manager.regularWifiSSID)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(10)
            }
        }
        .padding(20)
        .frame(width: 430)
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK {
            manager.queueFilesToSend(panel.urls)
        }
    }

    private func iconName(for type: NearbyDeviceType) -> String {
        switch type {
        case .phone: return "iphone.gen3"
        case .tablet: return "ipad"
        case .laptop: return "laptopcomputer"
        case .watch: return "applewatch"
        case .tv: return "tv"
        case .unknown: return "desktopcomputer"
        }
    }
}
