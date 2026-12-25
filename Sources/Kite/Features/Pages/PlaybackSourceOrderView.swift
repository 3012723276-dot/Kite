#if os(iOS)
import SwiftUI

/// Beta8: 播放源顺序 — drag to reorder the four playback sources.
/// Playback prefers the first source that has the song and walks
/// down this order on a miss; a manual switch in the player menu
/// pins its source ahead of the order until the next switch.
struct PlaybackSourceOrderView: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        List {
            Section {
                ForEach(settings.playbackSourceOrder) { source in
                    HStack(spacing: 10) {
                        Text(source.displayName)
                        if source == settings.preferredPlaybackSource {
                            Image(systemName: "checkmark")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                        }
                        Spacer()
                    }
                }
                .onMove { offsets, destination in
                    settings.playbackSourceOrder.move(
                        fromOffsets: offsets, toOffset: destination)
                }
            } footer: {
                Text("歌曲优先用它所属平台的音源，不跳源；只有原平台确认没有对应版本时，才按此顺序兜底。")
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("播放源顺序")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
