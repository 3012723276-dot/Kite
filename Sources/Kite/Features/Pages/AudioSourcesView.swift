import SwiftUI

/// Beta26: 查看音源 — everything that used to sit under 设置→音源
/// (the source switches and their hints) moved behind this page.
/// Order: QQ音乐 / 汽水音乐 / pyncmd locked on, then the eight
/// bundled lx sources each with its own switch, 酷狗/酷我音乐 last.
struct AudioSourcesView: View {
    @EnvironmentObject private var settings: SettingsManager
    @ObservedObject private var pluginManager = PluginManager.shared

    private var bundledPlugins: [InstalledPlugin] {
        BundledAudioSources.all.compactMap { pluginManager.plugin(id: $0.id) }
    }

    var body: some View {
        Form {
            Section {
                ForEach([AudioSourceID.qqmusic, .qishui, .pyncmd], id: \.self) { source in
                    Toggle(source.displayName, isOn: .constant(true))
                        .tint(.green)
                        .disabled(true)
                }
                ForEach(bundledPlugins) { plugin in
                    Toggle(plugin.manifest.name, isOn: Binding(
                        get: { plugin.isEnabled },
                        set: { isEnabled in
                            pluginManager.setEnabled(isEnabled, pluginID: plugin.id)
                            if isEnabled {
                                settings.enablePluginAudioSources = true
                            }
                        }
                    ))
                    .tint(.green)
                }
                // Kugou and Kuwo share one switch, always last.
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
                Text("QQ音乐、汽水音乐与 pyncmd 音源固定开启：取链失败时依次用QQ音乐、汽水音乐、pyncmd、酷狗/酷我音乐找替代链接")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("pyncmd 是补网易云会员歌曲的：没开通网易云会员时靠它才能听会员歌，所以锁定开启、不能关")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("因版权问题，部分歌曲目前暂不支持播放，建议从云端导入")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("音源")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("查看音源")
    }
}
