import SwiftUI

/// Sleep timer: playback stops after a while, as Stop would (the position is
/// saved for Resume, and the Apple TV goes to sleep on its own schedule).
/// It belongs to what is playing, so it ends with it.
extension AppModel {
    static let sleepMinutes = [15, 30, 45, 60, 90, 120]

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        sleepAtEnd = false
        guard let minutes else { sleepAt = nil; return }
        let at = Date().addingTimeInterval(Double(minutes) * 60)
        sleepAt = at
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, at.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            self.sleepAt = nil
            self.sleepTask = nil
            if self.canControl { self.stop() }
        }
    }
}

extension AppModel {
    func setSleepAtEnd() {
        setSleepTimer(minutes: nil)
        sleepAtEnd = true
        autoNextAt = nil
    }

    var playsEpisode: Bool {
        guard let file = live?.session?.file, let name = file.name else { return false }
        return Fmt.name(name, file.nameInfo).episode != nil
    }
}

/// The timer's choices, for the player's menu, its keyboard menu and the
/// Playback menu.
struct SleepTimerItems: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(model.playsEpisode ? "At the End of This Episode" : "At the End of This Film") { model.setSleepAtEnd() }
        Divider()
        ForEach(AppModel.sleepMinutes, id: \.self) { m in
            Button(m < 60 ? "In \(m) Minutes" : m == 60 ? "In 1 Hour" : m == 90 ? "In 1½ Hours" : "In \(m / 60) Hours") {
                model.setSleepTimer(minutes: m)
            }
        }
        if model.sleepAt != nil || model.sleepAtEnd {
            Divider()
            Button("Turn Off Sleep Timer") { model.setSleepTimer(minutes: nil) }
        }
    }
}

/// Under the player's tracks: "Sleep Timer", or when it stops.
struct SleepTimerMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let on = model.sleepAt != nil || model.sleepAtEnd
        let label = model.sleepAtEnd ? (model.playsEpisode ? "Stops after this episode" : "Stops after this film")
            : model.sleepAt.map { "Stops at " + $0.formatted(date: .omitted, time: .shortened) } ?? "Sleep Timer"
        Menu {
            SleepTimerItems()
        } label: {
            Label(label, systemImage: on ? "moon.zzz.fill" : "moon.zzz")
        }
        // A quiet capsule, not a bare link, which is easy to miss.
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.callout)
        .foregroundStyle(on ? .primary : .secondary)
        .help("Stop playing after a while; Resume continues from there")
        .disabled(!model.canControl)
        .keyFocus(.sleep, radius: 8) { SleepTimerItems() }
    }
}
