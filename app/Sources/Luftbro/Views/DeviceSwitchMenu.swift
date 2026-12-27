import SwiftUI

/// The device that is playing, as a toolbar menu: pick another Apple TV (or
/// This Mac) and playback moves there at the current position.
struct DeviceSwitchMenu: View {
    @Environment(AppModel.self) private var model
    let name: String

    var body: some View {
        let device = model.live?.session?.device
        let current = device?.id
        Menu {
            DeviceSwitchItems()
        } label: {
            // While moving: "Living Room → Bedroom…" until the new TV reports.
            if let pending = model.pendingDeviceID, pending != current,
               let target = model.devices.first(where: { $0.id == pending }) {
                Label { Text("\(name) → \(target.displayName)…") } icon: { target.deviceKind.icon }
            } else {
                Label { Text(name) } icon: { (device?.deviceKind ?? .airplay).icon }
            }
        }
        .labelStyle(.titleAndIcon)
        .fixedSize()
        .help((device?.deviceKind.label.map { "Playing over \($0). " } ?? "")
              + "Move playback to another TV or This Mac — it continues where it is")
        .keyFocus(.device, radius: 8) { DeviceSwitchItems() }
    }
}

/// The menu's items, for the toolbar menu and for its keyboard menu.
private struct DeviceSwitchItems: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let current = model.live?.session?.device?.id
        Section("Play on") {
            ForEach(model.devices) { d in
                // A checkmark on the one playing, beside its icon.
                Toggle(isOn: Binding(get: { d.id == current }, set: { _ in model.switchDevice(d.id) })) {
                    Label { Text(d.menuTitle) } icon: { d.deviceKind.icon }
                }
                .disabled(d.reachability == .offline || d.id == current || !model.canControl)
            }
        }
        Divider()
        Button("Scan for TVs") { Task { await model.loadDevices(.refresh) } }
            .disabled(model.scanning)
    }
}
