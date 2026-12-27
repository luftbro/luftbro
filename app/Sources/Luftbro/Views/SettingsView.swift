import SwiftUI

struct SettingsView: View {
    @AppStorage("autoOpenDiagnostics") private var autoOpenDiagnostics = false
    @AppStorage(Updater.autoCheckKey) private var checkForUpdates = true
    @AppStorage(AppModel.darkScreenKey) private var darkScreen = true
    @AppStorage(AppModel.autoNextKey) private var autoNext = true

    var body: some View {
        Form {
            Section("Playback") {
                row("Play the next episode automatically",
                    "During the end credits, and only within the same show. After three in a row without a sign of you, Luftbro asks first.",
                    Binding(get: { autoNext }, set: { autoNext = $0; AppModel.current?.autoNextChanged($0) }))
                row("Darken the Mac’s screen while playing on a TV",
                    "A couple of seconds after a film starts, unless you’re using the Mac. The playback keys work in the dark; move the mouse to bring the screen back.",
                    Binding(get: { darkScreen }, set: { darkScreen = $0; AppModel.current?.darkScreenChanged($0, now: false) }))
                row("The Mac’s volume keys control the TV",
                    "While Luftbro is in front. Needs the Accessibility permission, which macOS asks for.",
                    Binding(get: { VolumeKeys.shared.enabled }, set: { VolumeKeys.shared.enabled = $0 }))
            }
            if AppModel.current?.subtitleSearchOffered == true {
                Section("OpenSubtitles") { SubtitleAccount() }
            }
            Section("Luftbro") {
                if Updater.shared.isAvailable {
                    row("Check for updates automatically",
                        "Once a day, Luftbro asks GitHub for the newest release. Installing it is always up to you.",
                        $checkForUpdates)
                }
                row("Show Diagnostics when playback fails",
                    "Measurements are always recorded, so Diagnostics has the full history whenever you open it.",
                    $autoOpenDiagnostics)
            }
        }
        .formStyle(.grouped)
        .tint(Brand.tint)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, _ caption: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
            Text(caption)
        }
    }
}

/// Who is signed in to OpenSubtitles, and the way in and out.
private struct SubtitleAccount: View {
    @State private var account: OnlineSubtitleAccount?
    @State private var username = UserDefaults.standard.string(forKey: SubtitleSearch.usernameKey) ?? ""
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        Group {
            if account?.signedIn == true {
                LabeledContent {
                    Button("Sign Out") { Task { account = try? await AppModel.current?.backend.onlineSubtitleSignOut() } }
                } label: {
                    Text("Signed in as \(account?.username ?? username)")
                    if let left = account?.remaining { Text("\(left) downloads left today") }
                }
            } else {
                TextField("Username", text: $username)
                SecureField("Password", text: $password).onSubmit(signIn)
                LabeledContent {
                    Button("Sign In", action: signIn).disabled(busy || username.isEmpty || password.isEmpty)
                } label: {
                    if let problem {
                        Text(problem).foregroundStyle(.orange)
                    } else {
                        Link("Create a free account", destination: URL(string: "https://www.opensubtitles.com/newuser")!)
                            .foregroundStyle(.tint)
                    }
                }
            }
        }
        .task { account = try? await AppModel.current?.backend.onlineSubtitleAccount() }
    }

    private func signIn() {
        guard !busy, let model = AppModel.current else { return }
        let name = username.trimmingCharacters(in: .whitespaces)
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let r = try await model.backend.onlineSubtitleSignIn(username: name, password: password)
                guard r.ok == true, r.signedIn == true else { problem = r.error ?? "Couldn’t sign in."; return }
                account = r
                password = ""
                if !model.isMock { UserDefaults.standard.set(name, forKey: SubtitleSearch.usernameKey) }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
