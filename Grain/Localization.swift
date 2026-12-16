import SwiftUI

enum Language: String, CaseIterable {
    case en, ru

    static var current: Language {
        Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .en
    }

    var bundle: Bundle {
        guard let path = Bundle.main.path(forResource: rawValue, ofType: "lproj") else { return .main }
        return Bundle(path: path) ?? .main
    }

    var flag: NSImage {
        let image = Bundle.main.url(forResource: rawValue, withExtension: "svg").flatMap(NSImage.init(contentsOf:)) ?? NSImage()
        image.size = NSSize(width: 21, height: 14)
        image.isTemplate = false
        return image
    }
}

func tr(_ key: String, _ arguments: CVarArg...) -> String {
    let format = Language.current.bundle.localizedString(forKey: key, value: nil, table: nil)
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}

struct LanguageMenu: View {
    @AppStorage("language") private var language = Language.en

    var body: some View {
        Menu {
            ForEach(Language.allCases, id: \.self) { item in
                Toggle(isOn: Binding(get: { item == language }, set: { _ in language = item })) {
                    Label {
                        Text(tr(item == .en ? "english" : "russian"))
                    } icon: {
                        Image(nsImage: item.flag)
                    }
                }
            }
        } label: {
            Image(systemName: "globe")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(width: 36, height: 28).fixedSize().foregroundStyle(.tint)
        .accessibilityLabel(tr("language")).help(tr("language"))
    }
}
