import SwiftUI

/// Beta26: 查看音源 — everything that used to sit under 设置→音源
/// (the source switches and their hints) moved behind this page.
/// Beta31: one reorderable list — QQ音乐 / 汽水音乐 / pyncmd
/// (locked on, but reorderable), the plugin sources
/// each with its own switch, and the combined 酷狗/酷我音乐
/// row. Gray tracks try enabled sources in this exact order.
/// Beta32: user-imported plugin sources sync into this
/// list automatically on import, switchable and
/// sortable like the bundled ones.
struct AudioSourcesView: View {
    @EnvironmentObject private var settings: SettingsManager
    @ObservedObject private var pluginManager = PluginManager.shared

    var body: some View {
        Form {
            Section {
                ForEach(settings.audioSourceOrder, id: \.self) { token in
                    row(for: token)
                }
                .onMove { offsets, destination in
                    settings.audioSourceOrder.move(
                        fromOffsets: offsets,
                        toOffset: destination)
                }
                Text("QQ音乐、汽水音乐与 pyncmd 音源固定开启、不能关，但可以排序；取链失败时按上面排的顺序依次找替代链接")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("pyncmd 是补网易云会员歌曲的：没开通网易云会员时靠它才能听会员歌，所以锁定开启、不能关")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("导入的插件音源会自动同步到这里，可以开关和排序")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("因版权问题，部分歌曲目前暂不支持播放，建议从云端导入")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("音源")
                    Text("长按拖动可以排序：遇到灰度歌曲时，会按这里排的顺序依次试每个音源能不能播放，排越前越先试")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("查看音源")
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                EditButton()
            }
        }
        #endif
    }

    @ViewBuilder
    private func row(for token: String) -> some View {
        if token == "builtin:kugouKuwo" {
            // Kugou and Kuwo share one switch and one slot
            // in the order; kugou is tried before kuwo.
            Toggle("酷狗/酷我音乐", isOn: Binding(
                get: {
                    settings.enabledAudioSourceIDs.contains(.kugou)
                        && settings.enabledAudioSourceIDs.contains(.kuwo)
                },
                set: { isEnabled in
                    if isEnabled {
                        settings.enabledAudioSourceIDs.insert(.kugou)
                        settings.enabledAudioSourceIDs.insert(.kuwo)
                    } else {
                        settings.enabledAudioSourceIDs.remove(.kugou)
                        settings.enabledAudioSourceIDs.remove(.kuwo)
                    }
                }
            ))
            .tint(.green)
        } else if token.hasPrefix("builtin:"),
                  let source = AudioSourceID(
                    rawValue: String(token.dropFirst("builtin:".count))) {
            // Locked sources: always on, switch disabled,
            // but the row still moves in the order.
            Toggle(source.displayName, isOn: .constant(true))
                .tint(.green)
                .disabled(true)
        } else if token.hasPrefix("plugin:"),
                  let plugin = pluginManager.plugin(
                    id: String(token.dropFirst("plugin:".count))) {
            Toggle(plugin.manifest.name, isOn: Binding(
                get: { plugin.isEnabled },
                set: { isEnabled in
                    pluginManager.setEnabled(
                        isEnabled, pluginID: plugin.id)
                    if isEnabled {
                        settings.enablePluginAudioSources = true
                    }
                }
            ))
            .tint(.green)
        }
    }
}
