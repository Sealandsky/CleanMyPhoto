import SwiftUI
import Photos

// MARK: - Year Book Customize Sheet
/// 年份相册外观自定义弹窗：
/// 支持切换书脊配色（8 种预设书装色）与从当年照片中挑选封面。
struct YearBookCustomizeSheet: View {
    let year: Int
    @ObservedObject var manager: TimelineArchiveManager

    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [PHAsset] = []
    @State private var isLoading = true

    private var selectedSpineID: String {
        manager.yearBookSpinePalette(for: year).rawValue
    }

    private var selectedCoverID: String? {
        manager.yearCustomizations[year]?.customCoverAssetID
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // 1. 书脊配色选择
                    spineColorSection

                    // 2. 封面照片选择
                    coverPhotoSection
                }
                .padding(.vertical, 16)
            }
            .background(Color.pageBackground)
            .navigationTitle(String(localized: "Customize Album"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "Reset")) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        manager.resetYearCustomization(year: year)
                    }
                    .disabled(manager.yearCustomizations[year] == nil)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .task {
                isLoading = true
                candidates = await manager.fetchYearCandidateAssets(for: year)
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var spineColorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Spine Color"))
                .font(.system(.headline, design: .rounded))
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(YearBookSpinePalette.allCases) { palette in
                        let isSelected = (palette.rawValue == selectedSpineID)
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            manager.updateYearCustomization(year: year, spineColorID: palette.rawValue)
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(palette.color)
                                        .frame(width: 40, height: 40)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                                        )

                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundColor(palette.coverInkColor)
                                    }
                                }
                                .overlay(
                                    Circle()
                                        .stroke(Color.accentColor, lineWidth: 2.5)
                                        .padding(-4)
                                        .opacity(isSelected ? 1 : 0)
                                )

                                Text(palette.displayName)
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundColor(isSelected ? .primary : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
        }
    }

    private var coverPhotoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Cover Photo"))
                .font(.system(.headline, design: .rounded))
                .padding(.horizontal, 16)

            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if candidates.isEmpty {
                Text(String(localized: "No photos available for this year"))
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(candidates, id: \.localIdentifier) { asset in
                        let isSelected = (asset.localIdentifier == selectedCoverID)
                        CandidateCoverThumbnail(asset: asset, isSelected: isSelected)
                            .onTapGesture {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                manager.updateYearCustomization(
                                    year: year,
                                    customCoverAssetID: asset.localIdentifier
                                )
                            }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

private struct CandidateCoverThumbnail: View {
    let asset: PHAsset
    let isSelected: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(Color(.systemGray5))
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 3)
            )

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.white, Color.accentColor)
                    .padding(6)
            } else if asset.isFavorite {
                Image(systemName: "heart.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .padding(6)
            }
        }
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 300, height: 400),
                contentMode: .aspectFill,
                options: options
            ) { img, _ in
                if let img {
                    self.image = img
                }
            }
        }
    }
}
