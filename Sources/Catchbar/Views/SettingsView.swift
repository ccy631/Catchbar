import SwiftUI

public struct SettingsView: View {
    @Bindable public var settings: AppSettings
    public var onSelectCustomDirectory: () -> Void

    public init(settings: AppSettings, onSelectCustomDirectory: @escaping () -> Void) {
        self.settings = settings
        self.onSelectCustomDirectory = onSelectCustomDirectory
    }

    public var body: some View {
        Form {
            Section("截图监听目录") {
                LabeledContent("当前目录") {
                    Text(settings.effectiveWatchDirectoryDisplayPath)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack {
                    Button("更改目录…") {
                        onSelectCustomDirectory()
                    }
                    if settings.customDirectoryPath != nil {
                        Button("恢复系统默认") {
                            settings.resetToSystemDirectory()
                        }
                    }
                }
            }

            Section("灵动岛行为") {
                Stepper(
                    "保留展示数量上限：\(settings.maxDisplayCount) 张",
                    value: $settings.maxDisplayCount,
                    in: 5...30
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("悬停触发延迟（防误触）")
                        Spacer()
                        Text("\(Int(settings.hoverOpenDelayMs)) ms")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.hoverOpenDelayMs, in: 50...300, step: 5)
                }

                Toggle("新截图落地时自动探头提示", isOn: $settings.autoPeekOnNewScreenshot)

                Toggle("拖出成功后将原图移到废纸篓", isOn: $settings.deleteAfterDrag)
                Text("适合截图即用即弃，延迟 1.5 秒执行")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("触控板触感反馈", isOn: $settings.hapticFeedbackEnabled)
            }

            Section("启动") {
                Toggle(
                    "开机自启",
                    isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.setLaunchAtLogin($0) }
                    )
                )
                if let errorMessage = settings.launchAtLoginErrorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 400)
        .onAppear {
            settings.refreshLaunchAtLoginStatus()
        }
    }
}
