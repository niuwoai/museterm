import SwiftUI

/// Host-owned editor for a plugin-declared preference. Values are stored per plugin in
/// UserDefaults and read back by `TerminalPluginRunner.preferenceValues`.
struct TerminalPluginPreferenceEditor: View {
    let pluginID: String
    let preference: TerminalPluginPreference

    @State private var textValue: String
    @State private var boolValue: Bool

    init(pluginID: String, preference: TerminalPluginPreference) {
        self.pluginID = pluginID
        self.preference = preference
        let stored = UserDefaults.standard.dictionary(forKey: Self.defaultsKey(pluginID)) ?? [:]
        switch preference.kind {
        case .boolean:
            _boolValue = State(initialValue: stored[preference.name] as? Bool ?? preference.defaultBool ?? false)
            _textValue = State(initialValue: "")
        case .text:
            _boolValue = State(initialValue: false)
            _textValue = State(initialValue: stored[preference.name] as? String ?? preference.defaultString ?? "")
        case .dropdown:
            _boolValue = State(initialValue: false)
            _textValue = State(initialValue: stored[preference.name] as? String
                ?? preference.defaultString
                ?? preference.choices.first?.value ?? "")
        }
    }

    var body: some View {
        switch preference.kind {
        case .boolean:
            Toggle(preference.title, isOn: Binding(
                get: { boolValue },
                set: { value in
                    boolValue = value
                    save(value)
                }
            ))
            .font(.caption)
        case .text:
            HStack(spacing: 8) {
                Text(preference.title)
                    .font(.caption)
                TextField("", text: Binding(
                    get: { textValue },
                    set: { value in
                        textValue = value
                        save(value)
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            }
        case .dropdown:
            HStack(spacing: 8) {
                Text(preference.title)
                    .font(.caption)
                Picker("", selection: Binding(
                    get: { textValue },
                    set: { value in
                        textValue = value
                        save(value)
                    }
                )) {
                    ForEach(preference.choices, id: \.value) { choice in
                        Text(choice.title).tag(choice.value)
                    }
                }
                .labelsHidden()
                .font(.caption)
            }
        }
    }

    private func save(_ value: Any) {
        let key = Self.defaultsKey(pluginID)
        var values = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        values[preference.name] = value
        UserDefaults.standard.set(values, forKey: key)
    }

    private static func defaultsKey(_ pluginID: String) -> String {
        "plugin.preferences.\(pluginID)"
    }
}
