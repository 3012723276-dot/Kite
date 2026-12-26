import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// 运行日志 — inspect, copy and clear `RunLogStore` entries. Entry point is
/// iOS-only (Settings / About); the view compiles on macOS for the shared
/// `Destination` registration.
struct RunLogView: View {
    @ObservedObject private var store = RunLogStore.shared
    @State private var showClearConfirmation = false
    /// Beta31: log exported to a .txt file so the share
    /// sheet can save it to Files.
    @State private var shareFileURL: URL?

    var body: some View {
        Group {
            if store.entries.isEmpty {
                EmptyStateView(
                    icon: "list.bullet.rectangle",
                    title: "暂无运行日志",
                    subtitle: "应用运行中的关键事件会记录在这里"
                )
            } else {
                List {
                    Section {
                        ForEach(store.entries.reversed()) { entry in
                            entryRow(entry)
                        }
                    } footer: {
                        Text("日志保存在本机，不包含密码或 Cookie；反馈问题时可分享保存到文件后附上")
                    }
                    Section {
                        PlayerClearanceSpacer()
                            .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .navigationTitle("运行日志")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let shareFileURL {
                    ShareLink(item: shareFileURL) {
                        Label("分享日志",
                              systemImage: "square.and.arrow.up")
                    }
                    .disabled(store.entries.isEmpty)
                }
                Button {
                    copyLog()
                } label: {
                    Label("复制日志", systemImage: "doc.on.doc")
                }
                .disabled(store.entries.isEmpty)

                Button(role: .destructive) {
                    showClearConfirmation = true
                } label: {
                    Label("清空日志", systemImage: "trash")
                }
                .disabled(store.entries.isEmpty)
            }
        }
        .onAppear { prepareShareFile() }
        .onChange(of: store.entries.count) { _ in
            prepareShareFile()
        }
        .confirmationDialog("清空运行日志？", isPresented: $showClearConfirmation) {
            Button("清空日志", role: .destructive) {
                store.clear()
                store.log(String(localized: "运行日志已清空"), category: "log")
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func entryRow(_ entry: RunLogStore.Entry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(entry.level.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(levelColor(entry.level))
                Text(entry.category)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(entry.date.formatted(date: .abbreviated, time: .standard))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(entry.message)
                .font(.system(size: 13))
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    private func levelColor(_ level: RunLogStore.Level) -> Color {
        switch level {
        case .info: return Theme.accent
        case .warning: return .orange
        case .error: return .red
        }
    }

    private func prepareShareFile() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Pinely-运行日志.txt")
        do {
            try store.exportText().write(
                to: url, atomically: true, encoding: .utf8)
            shareFileURL = url
        } catch {
            shareFileURL = nil
        }
    }

    private func copyLog() {
        let text = store.exportText()
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        ToastCenter.shared.show(String(localized: "日志已复制"))
    }
}
