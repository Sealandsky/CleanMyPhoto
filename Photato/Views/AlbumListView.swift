
import SwiftUI
import Photos

struct AlbumListView: View {
    @ObservedObject var albumManager: AlbumManager
    @ObservedObject var onThisDayManager: OnThisDayManager
    @ObservedObject var timelineArchiveManager: TimelineArchiveManager
    var onAlbumSelect: ((AlbumModel) -> Void)? = nil
    var onYearGroupSelect: ((OnThisDayYearGroup) -> Void)? = nil
    var onMonthArchiveSelect: ((TimelineMonthItem) -> Void)? = nil
    var onAllYearsSelect: (() -> Void)? = nil
    var onMyAlbumsList: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            // 模块之间统一留 8pt 间距；顶部再补 10pt，让首屏内容不与导航栏贴得太紧。
            // 各模块内部仍保留自身 padding，此处只做模块级的额外呼吸感。
            VStack(spacing: 8) {
                // 1. 顶部「往年今日」年份卡片区
                OnThisDaySectionView(manager: onThisDayManager) { group in
                    onYearGroupSelect?(group)
                }

                // 2 + 3. 个人相簿：分区标题与横滑列表属于同一模块，
                // 合并为一组（内部 spacing 0），避免被外层模块间距把标题和卡片拉开。
                VStack(spacing: 0) {
                    albumsSectionHeader

                    // 相簿横滑列表
                    if !albumManager.hasLoadedOnce || albumManager.isLoadingAlbums {
                        skeletonRow
                    } else if albumManager.albums.isEmpty {
                        emptyAlbumsView
                    } else {
                        albumsScrollRow
                    }
                }

                // 4. 时光归档模块
                TimelineArchiveSectionView(
                    manager: timelineArchiveManager,
                    onMonthSelect: { item in
                        onMonthArchiveSelect?(item)
                    },
                    onViewAllYears: {
                        onAllYearsSelect?()
                    }
                )
            }
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .background(Color.pageBackground)
        .scrollIndicators(.hidden)  // 隐藏滚动条
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .refreshable {
            async let refreshAlbums: () = albumManager.fetchUserAlbums()
            async let refreshOnThisDay: () = onThisDayManager.fetchOnThisDay(forceRefresh: true)
            async let refreshTimeline: () = timelineArchiveManager.loadTimeline(forceRefresh: true)
            _ = await (refreshAlbums, refreshOnThisDay, refreshTimeline)
        }
    }

    // MARK: - Section Header
    /// 「我的相册」标题行：右侧为箭头入口，点击进入完整相册列表页（新建相册在该页右上角）。
    private var albumsSectionHeader: some View {
        Button {
            onMyAlbumsList?()
        } label: {
            HStack(alignment: .center, spacing: 4) {
                Text(String(localized: "My Albums"))
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundColor(.primary)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundColor(.accentColor)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "My Albums"))
        .accessibilityAddTraits(.isButton)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 0)
    }

    // MARK: - Albums Horizontal Scroll Row
    private var albumsScrollRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 16) {
                ForEach(albumManager.albums) { album in
                    // 堆叠相簿卡片：最多 3 张封面堆叠 + 名称/数量
                    AlbumStackCell(album: album)
                        .frame(width: 140, height: 152)
                        .onTapGesture {
                            onAlbumSelect?(album)
                        }
                }
            }
            .padding(.horizontal, 16)
            // 上下留白需容纳卡片投影（radius 12 + y 5 ≈ 17pt），否则被 ScrollView 裁切
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
    }

    // MARK: - Skeleton Horizontal Row
    private var skeletonRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(0..<3, id: \.self) { _ in
                    AlbumCellSkeleton()
                        .frame(width: 140, height: 152)
                }
            }
            .padding(.horizontal, 16)
            // 与真实列表保持相同上下留白，避免骨架屏切换时高度跳动
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
    }

    private var emptyAlbumsView: some View {
        Button {
            onMyAlbumsList?()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 24, weight: .medium, design: .rounded))
                    .foregroundColor(.accentColor)

                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "No Albums Found"))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)

                    Text(String(localized: "You haven't created any albums yet."))
                        .font(.system(size: 13, design: .rounded))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(Color(.tertiaryLabel))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
            .background(Color.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 20)
    }
}

// MARK: - Album Cell Skeleton
struct AlbumCellSkeleton: View {
    var body: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 20)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.gray.opacity(0.18))
                .frame(width: 80, height: 80)
            Spacer(minLength: 8)
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.gray.opacity(0.2))
                    .frame(height: 14)
                    .padding(.horizontal, 24)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.gray.opacity(0.15))
                    .frame(height: 12)
                    .padding(.horizontal, 44)
            }
            Spacer().frame(height: 16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 152)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AlbumStackCell.cardBackgroundColor)
        )
        .shimmering()
    }
}

#Preview {
    AlbumListView(
        albumManager: AlbumManager(photoManager: PhotoManager()),
        onThisDayManager: OnThisDayManager(),
        timelineArchiveManager: TimelineArchiveManager()
    )
}
