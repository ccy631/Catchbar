import AppKit
import SwiftUI

/// Main Notch Dynamic Island SwiftUI view.
/// Renders pure `#000000` background seamlessly fused to the physical notch with continuous
/// bottom curvature, subtle highlight border, Spring transitions, peek banner, and horizontal screenshot strip.
public struct NotchIslandView: View {
    public let uiState: IslandUIState
    public let store: ScreenshotStore
    public let onDragStateChanged: (Bool) -> Void
    public let onContextMenuStateChanged: (Bool) -> Void
    public let onOpenSettings: () -> Void

    public init(
        uiState: IslandUIState,
        store: ScreenshotStore,
        onDragStateChanged: @escaping (Bool) -> Void,
        onContextMenuStateChanged: @escaping (Bool) -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.uiState = uiState
        self.store = store
        self.onDragStateChanged = onDragStateChanged
        self.onContextMenuStateChanged = onContextMenuStateChanged
        self.onOpenSettings = onOpenSettings
    }

    private var currentSize: CGSize {
        switch uiState.displayState {
        case .collapsed:
            return uiState.geometry.collapsedVisualSize
        case .peeking:
            return uiState.geometry.peekVisualSize
        case .expanded:
            return uiState.geometry.expandedVisualSize
        }
    }

    private var bottomRadius: CGFloat {
        switch uiState.displayState {
        case .collapsed:
            return uiState.geometry.hasPhysicalNotch ? 10 : 5
        case .peeking:
            return 18
        case .expanded:
            return 24
        }
    }

    private var islandShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: 0,
            style: .continuous
        )
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                islandShape
                    .fill(Color.black)

                // Subtle rim highlight when expanded/peeking, or faint guide edge on non-notch fallback capsule.
                if uiState.displayState != .collapsed {
                    islandShape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.05),
                                    Color.white.opacity(0.16),
                                    Color.white.opacity(0.08)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                } else if !uiState.geometry.hasPhysicalNotch {
                    islandShape
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                }

                // Stop rendering inner subtree completely when collapsed for ~0% idle CPU & minimal memory.
                if uiState.displayState == .expanded {
                    expandedContent
                        .padding(.top, uiState.geometry.contentTopInset)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                } else if uiState.displayState == .peeking {
                    peekContent
                        .padding(.top, uiState.geometry.contentTopInset)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .transition(.opacity)
                }
            }
            .frame(width: currentSize.width, height: currentSize.height, alignment: .top)
            .clipShape(islandShape)
            .shadow(
                color: uiState.displayState == .collapsed ? .clear : Color.black.opacity(0.45),
                radius: uiState.displayState == .collapsed ? 0 : 18,
                x: 0,
                y: uiState.displayState == .collapsed ? 0 : 8
            )
            .animation(
                .spring(response: 0.34, dampingFraction: 0.80, blendDuration: 0.08),
                value: uiState.displayState
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Expanded View

    private var expandedContent: some View {
        VStack(spacing: 10) {
            headerBar

            if store.items.isEmpty {
                emptyStateView
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(store.items) { item in
                            ScreenshotCardView(
                                item: item,
                                thumbnail: store.thumbnail(for: item),
                                isCopied: store.copiedItemID == item.id,
                                isHovering: uiState.hoveredItemID == item.id,
                                onHoverChanged: { hovering in
                                    if hovering {
                                        uiState.hoveredItemID = item.id
                                    } else if uiState.hoveredItemID == item.id {
                                        uiState.hoveredItemID = nil
                                    }
                                },
                                onAppearRequestThumbnail: {
                                    store.requestThumbnailIfNeeded(for: item)
                                },
                                onCopy: {
                                    store.copyToClipboard(item)
                                },
                                onPreview: {
                                    store.preview(item)
                                },
                                onRevealInFinder: {
                                    store.revealInFinder(item)
                                },
                                onMoveToTrash: {
                                    store.moveToTrash(item)
                                },
                                onDragStateChanged: onDragStateChanged,
                                onContextMenuStateChanged: onContextMenuStateChanged
                            )
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 2)
                }
                .frame(height: ScreenshotCardView.cardHeight + 6)
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: store.settings.isWatchingPaused ? "pause.circle.fill" : "camera.viewfinder")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.settings.isWatchingPaused ? Color.orange : Color.white.opacity(0.9))

                Text("Catchbar")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))

                if !store.items.isEmpty {
                    Text("\(store.items.count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }

                if store.settings.isWatchingPaused {
                    Text("已暂停")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                }
            }

            Spacer()

            HStack(spacing: 6) {
                if !store.items.isEmpty {
                    Button {
                        store.clearPanelList()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "xmark.bin")
                                .font(.system(size: 10))
                            Text("清空列表")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(Color.white.opacity(0.72))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("仅清空面板展示列表，不删除原文件")
                }

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .frame(width: 24, height: 22)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("打开设置")
            }
        }
    }

    private var emptyStateView: some View {
        HStack(spacing: 10) {
            Image(systemName: "photo.stack")
                .font(.system(size: 20))
                .foregroundStyle(Color.white.opacity(0.32))
            VStack(alignment: .leading, spacing: 2) {
                Text("暂无最近截图")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.82))
                Text("监听目录：\(store.settings.effectiveWatchDirectoryDisplayPath)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: ScreenshotCardView.cardHeight + 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
                )
        )
    }

    // MARK: - Peek View (New Screenshot Toast)

    private var peekContent: some View {
        HStack(spacing: 10) {
            if let item = store.peekingItem ?? store.items.first {
                Group {
                    if let cgImage = store.thumbnail(for: item) {
                        Image(decorative: cgImage, scale: 2.0)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Color.white.opacity(0.1)
                            .overlay {
                                Image(systemName: "photo")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                    }
                }
                .frame(width: 54, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                )
                .onAppear {
                    store.requestThumbnailIfNeeded(for: item)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("新截图已捕获")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.95))
                    Text(item.resolutionText ?? item.fileName)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }
}
