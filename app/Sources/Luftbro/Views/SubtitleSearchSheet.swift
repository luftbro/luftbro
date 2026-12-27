import SwiftUI

/// Find Subtitles Online: sign in (once), then a list to pick from.
struct SubtitleSearchSheet: View {
    @Environment(AppModel.self) private var model
    @Bindable var search: SubtitleSearch
    @FocusState private var focus: Field?
    private enum Field { case username, password }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(search.step == .signIn ? "Sign In to OpenSubtitles" : "Find Subtitles Online")
                    .font(.title3.weight(.semibold))
                Text(search.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Group {
                switch search.step {
                case .checking: ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .signIn: signIn
                case .results: results
                }
            }
            .frame(height: 300, alignment: .top)
            Divider()
            footer
        }
        .padding(20)
        .frame(width: 440)
        .task { await search.begin() }
    }

    // MARK: Sign in

    private var signIn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Subtitles come from OpenSubtitles.com, with your own free account there (20 downloads a day). Your password is saved in a file only your user account on this Mac can read.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("Username", text: $search.username, prompt: Text("Username, not the email address"))
                .focused($focus, equals: .username)
                .onSubmit { focus = .password }
            SecureField("Password", text: $search.password, prompt: Text("Password"))
                .focused($focus, equals: .password)
                .onSubmit(submit)
            Link("Create a free account", destination: URL(string: "https://www.opensubtitles.com/newuser")!)
                .font(.callout)
            problem
            Spacer(minLength: 0)
            Text("A search tells OpenSubtitles the film’s title and a fingerprint of the file. They also see your IP address. Nothing is sent until you sign in.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
        .disabled(search.busy)
        .onAppear { focus = search.username.isEmpty ? .username : .password }
    }

    private func submit() { Task { await search.signIn() } }

    @ViewBuilder private var problem: some View {
        if let error = search.error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Results

    private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Language", selection: Binding(get: { search.language }, set: { search.pickLanguage($0) })) {
                    ForEach(SubtitleSearch.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                .fixedSize()
                .disabled(search.downloading != nil)
                Spacer()
                if let left = search.account?.remaining {
                    Text(left == 1 ? "1 download left today" : "\(left) downloads left today")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            problem
            if let found = search.results {
                if found.isEmpty {
                    message("No \(SubtitleSearch.name(search.language)) subtitles found.")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(found) { ResultRow(result: $0, search: search) }
                        }
                    }
                }
            } else if search.error == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            // The credit their terms ask for, wherever subtitles are searched.
            Text("Subtitles provided by [OpenSubtitles.com](https://opensubtitles.com)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if search.step == .results {
                Button("Sign Out") { Task { await search.signOut() } }
                    .buttonStyle(.borderless)
                    .disabled(search.downloading != nil)
            }
            Button("Cancel", role: .cancel) { model.subtitleSearch = nil }
                .keyboardShortcut(.cancelAction)
            if search.step == .signIn {
                Button("Sign In", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(search.busy || search.username.isEmpty || search.password.isEmpty)
            }
        }
    }
}

private struct ResultRow: View {
    let result: OnlineSubtitle
    let search: SubtitleSearch
    @State private var hovering = false

    var body: some View {
        Button { Task { await search.download(result) } } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.release ?? "Untitled").lineLimit(1).truncationMode(.middle)
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(result.sameRelease == true ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                ZStack {
                    if search.downloading == result.fileId {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.down.circle").foregroundStyle(hovering ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                }
                .frame(width: 20, height: 20)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovering ? 0.08 : 0.03)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(search.downloading != nil)
        .help(result.release ?? "")
    }

    private var details: String {
        [result.film,
         result.sameRelease == true ? "Same release as yours" : nil,
         result.forced == true ? "Foreign parts only" : nil,
         result.hearingImpaired == true ? "SDH" : nil,
         result.aiTranslated == true ? "Translated by AI" : nil,
         result.trusted == true ? "Trusted uploader" : nil,
         result.downloads.map { "\($0.formatted()) downloads" }].compactMap { $0 }.joined(separator: " · ")
    }
}
