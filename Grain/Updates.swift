import SwiftUI
import Sparkle

struct GrainRelease: Decodable {
    struct Asset: Decodable {
        let name: String
    }

    let tag_name: String
    let body: String?
    let assets: [Asset]

    var version: String {
        String(tag_name.dropFirst(tag_name.lowercased().hasPrefix("v") ? 1 : 0))
    }

    var hasInstaller: Bool {
        Set(assets.map(\.name)).isSuperset(of: ["Grain.dmg", "appcast.xml"])
    }

    func isNewer(than installed: String) -> Bool {
        guard version.wholeMatch(of: /[0-9]+(?:\.[0-9]+){0,2}/) != nil else { return false }
        let remote = version.split(separator: ".").compactMap { Int($0) }
        let local = installed.split(separator: ".").compactMap { Int($0) }
        return (local + [0, 0]).prefix(3).lexicographicallyPrecedes((remote + [0, 0]).prefix(3))
    }

    func notes(from changelog: String) -> String {
        var lines: [String] = []
        var found = false
        for line in changelog.components(separatedBy: .newlines) {
            if line.hasPrefix("## ") {
                if found { break }
                let heading = line.dropFirst(3).split(separator: " ").first ?? ""
                found = heading.trimmingCharacters(in: CharacterSet(charactersIn: "[]vV")) == version
            } else if found {
                lines.append(line)
            }
        }
        let notes = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return notes.isEmpty ? body ?? "" : notes
    }
}

@MainActor
@Observable
final class UpdateChecker {
    enum Result {
        case available(GrainRelease, String)
        case current
        case failed
    }

    var result: Result?
    private(set) var checking = false
    private var started = false
    private var requested = false
    private var installer: SPUStandardUpdaterController?
    private let defaults = UserDefaults.standard
    private let skippedKey = "skippedRelease"
    private let repository = "FoXonWave/Grain"

    func check(manual: Bool) {
        guard manual || !started else { return }
        started = true
        requested = requested || manual
        guard !checking else { return }
        checking = true
        Task {
            defer {
                checking = false
                requested = false
            }
            do {
                let latest = try await fetch("https://api.github.com/repos/\(repository)/releases/latest")
                guard let latest else {
                    if requested { result = .current }
                    return
                }
                let release = try JSONDecoder().decode(GrainRelease.self, from: latest)
                let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
                guard release.isNewer(than: installed) else {
                    if requested { result = .current }
                    return
                }
                guard requested || defaults.string(forKey: skippedKey) != release.version else { return }
                let path = "https://raw.githubusercontent.com/\(repository)/\(release.tag_name)/CHANGELOG.md"
                let data = try? await fetch(path)
                result = .available(release, release.notes(from: String(decoding: data ?? Data(), as: UTF8.self)))
            } catch {
                if requested { result = .failed }
            }
        }
    }

    private func fetch(_ address: String) async throws -> Data? {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Grain-macOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    func skip(_ release: GrainRelease) {
        defaults.set(release.version, forKey: skippedKey)
        result = nil
    }

    func update(_ release: GrainRelease) {
        result = nil
        guard release.hasInstaller else {
            if let url = URL(string: "https://github.com/\(repository)/releases/tag/\(release.tag_name)") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        if installer == nil {
            installer = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }
        installer?.checkForUpdates(nil)
    }
}

struct UpdatePanel: View {
    let checker: UpdateChecker

    private var width: CGFloat {
        switch checker.result {
        case .available: 520
        case .failed: 320
        default: 244
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch checker.result {
            case .available(let release, let notes):
                Text(tr("updateTitle", release.version)).font(.title2.bold())
                Text(tr("whatsNew")).font(.headline)
                ScrollView {
                    Text(verbatim: notes.isEmpty ? tr("noNotes") : notes)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 190)
                HStack {
                    Button(tr("skip")) { checker.skip(release) }
                    Spacer()
                    Button(tr("later")) { checker.result = nil }.keyboardShortcut(.cancelAction)
                    Button(tr(release.hasInstaller ? "install" : "viewRelease")) { checker.update(release) }
                        .keyboardShortcut(.defaultAction)
                }
            case .current, .failed:
                if case .failed = checker.result {
                    Text(tr("updateError")).font(.headline)
                } else {
                    Text(tr("upToDate")).font(.headline)
                }
                Button(tr("ok")) { checker.result = nil }
                    .keyboardShortcut(.defaultAction)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            case nil:
                EmptyView()
            }
        }.padding(20).frame(width: width)
    }
}
