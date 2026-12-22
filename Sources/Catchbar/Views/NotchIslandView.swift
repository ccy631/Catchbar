import AppKit
import SwiftUI

/// Hardware-matched notch silhouette with inverse concave top fillets that seamlessly
/// curve out of the top screen bezel.
public struct NotchShape: Shape {
    public var topRadius: CGFloat
    public var bottomRadius: CGFloat

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    public init(topRadius: CGFloat, bottomRadius: CGFloat) {
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
    }

    public func path(in rect: CGRect) -> Path {
        let t = max(0, min(topRadius, rect.width / 4))
        let b = max(0, min(bottomRadius, (rect.width - 2 * t) / 2, rect.height - t))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + t, y: rect.minY + t),
            control: CGPoint(x: rect.minX + t, y: rect.minY)
        )
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
            control: CGPoint(x: rect.minX + t, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
            control: CGPoint(x: rect.maxX - t, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - t, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

private struct BlurModifier: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.blur(radius: radius)
    }
}

/// Main Notch Dynamic Island SwiftUI view.
/// Renders pure `#000000` background seamlessly fused to the physical notch with inverse
/// top fillets, subtle highlight border, Spring transitions, horizontal peek wings, and screenshot strip.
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
            let base = uiState.geometry.collapsedVisualSize
            if uiState.isHoverIntent {
                if uiState.geometry.hasPhysicalNotch {
                    return CGSize(width: base.width + 8, height: base.height + 3)
                } else {
                    return CGSize(width: base.width + 10, height: base.height + 2)
                }
            }
            return base
        case .peeking:
            return uiState.geometry.peekVisualSize
        case .expanded:
            return uiState.geometry.expandedVisualSize
        }
    }

    private var topRadius: CGFloat {
        switch uiState.displayState {
        case .collapsed:
            return 0
        case .peeking:
            return 6
        case .expanded:
            return 10
        }
    }

    private var bottomRadius: CGFloat {
        switch uiState.displayState {
        case .collapsed:
            return uiState.geometry.hasPhysicalNotch ? 10 : 5
        case .peeking:
            return uiState.geometry.hasPhysicalNotch ? 12 : 14
        case .expanded:
            return 24
        }
    }

    private var islandShape: NotchShape {
        NotchShape(topRadius: topRadius, bottomRadius: bottomRadius)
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
                        .stroke(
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
                        .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                }

                // Stop rendering inner subtree completely when collapsed for ~0% idle CPU & minimal memory.
                if uiState.displayState == .expanded {
                    expandedContent
                        .padding(.top, uiState.geometry.contentTopInset)
                        .padding(.horizontal, 16 + topRadius)
                        .padding(.bottom, 12)
                        .transition(
                            .opacity
                                .combined(with: .scale(scale: 0.92, anchor: .top))
                                .combined(
                                    with: .modifier(
                                        active: BlurModifier(radius: 8),
                                        identity: BlurModifier(radius: 0)
                                    )
                                )
                        )
                } else if uiState.displayState == .peeking {
                    peekContent
                        .padding(.horizontal, topRadius + 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }
            }
            .frame(width: currentSize.width + 2 * topRadius, height: currentSize.height, alignment: .top)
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
            .animation(
                .spring(response: 0.25, dampingFraction: 0.7),
                value: uiState.isHoverIntent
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
                        ForEach(Array(store.items.enumerated()), id: \.element.id) { index, item in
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
                                onDragSucceeded: {
                                    if store.settings.hapticFeedbackEnabled {
                                        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                                    }
                                    if store.settings.deleteAfterDrag {
                                        store.trashAfterSuccessfulDrag(item)
                                    }
                                },
                                onContextMenuStateChanged: onContextMenuStateChanged
                            )
                            .opacity(uiState.cardsRevealed ? 1 : 0)
                            .offset(y: uiState.cardsRevealed ? 0 : 10)
                            .scaleEffect(uiState.cardsRevealed ? 1 : 0.94)
                            .animation(
                                .spring(response: 0.36, dampingFraction: 0.82)
                                    .delay(Double(min(index, 8)) * 0.03),
                                value: uiState.cardsRevealed
                            )
                            .transition(
                                .asymmetric(
                                    insertion: .move(edge: .leading).combined(with: .opacity),
                                    removal: .opacity.combined(with: .scale(scale: 0.8))
                                )
                            )
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 6)
                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.items.map(\.id))
                }
                .frame(height: ScreenshotCardView.cardHeight + 6)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.04),
                            .init(color: .black, location: 0.96),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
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

    // MARK: - Peek View (Horizontal Wings beside Notch)

    private var peekContent: some View {
        Group {
            if let item = store.peekingItem ?? store.items.first {
                if uiState.geometry.hasPhysicalNotch {
                    let thumbHeight = max(16, uiState.geometry.notchRect.height - 10)
                    let thumbWidth = round(thumbHeight * 1.5)
                    let wingContentWidth = max(thumbWidth, NotchGeometry.peekWingWidth - 8)

                    HStack(spacing: 0) {
                        HStack {
                            peekThumbnailView(for: item, width: thumbWidth, height: thumbHeight, cornerRadius: 5)
                            Spacer(minLength: 0)
                        }
                        .frame(width: wingContentWidth)

                        Spacer()
                            .frame(width: uiState.geometry.notchRect.width)

                        HStack(spacing: 4) {
                            Spacer(minLength: 0)
                            if store.items.count > 1 {
                                Text("\(store.items.count)")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Color.white.opacity(0.70))
                            }
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.green)
                        }
                        .frame(width: wingContentWidth)
                    }
                } else {
                    HStack(spacing: 8) {
                        peekThumbnailView(for: item, width: 30, height: 20, cornerRadius: 4)

                        Text("新截图")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.92))

                        Spacer(minLength: 4)

                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.green)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func peekThumbnailView(
        for item: ScreenshotItem,
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat
    ) -> some View {
        Group {
            if let cgImage = store.thumbnail(for: item) {
                Image(decorative: cgImage, scale: 2.0)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.white.opacity(0.1)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.4))
                    }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
        )
        .onAppear {
            store.requestThumbnailIfNeeded(for: item)
        }
    }
}
