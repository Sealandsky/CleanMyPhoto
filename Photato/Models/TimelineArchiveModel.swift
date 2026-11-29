import Foundation
import Photos

// MARK: - Timeline Month Item
/// 「时光归档」月份卡片数据模型：
/// 封装特定年月在图库中的照片资产、封面与数量信息。
struct TimelineMonthItem: Identifiable, Equatable, Hashable {
    /// 唯一标识，如 "2026-10"
    let id: String
    /// 归档年份，如 2026
    let year: Int
    /// 归档月份，1...12
    let month: Int
    /// 本地化月份文本（如 "10月"、"Oct"）
    let monthName: String
    /// 该月照片总数
    let photoCount: Int
    /// 代表封面照片（该月最新一张）
    let coverAsset: PHAsset?
    /// 该月起止时间
    let startDate: Date
    let endDate: Date

    var yearTitle: String {
        let currentLang = Locale.current.language.languageCode?.identifier ?? ""
        if currentLang.hasPrefix("zh") {
            return "\(year)年"
        }
        return "\(year)"
    }

    static func == (lhs: TimelineMonthItem, rhs: TimelineMonthItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.photoCount == rhs.photoCount &&
        lhs.coverAsset?.localIdentifier == rhs.coverAsset?.localIdentifier
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Timeline Year Group
/// 单年份归档聚合模型
struct TimelineYearGroup: Identifiable, Equatable {
    let year: Int
    var months: [TimelineMonthItem]

    var id: Int { year }

    var totalCount: Int {
        months.reduce(0) { $0 + $1.photoCount }
    }
}

// MARK: - Daily Cover Item
/// 月历单日封面数据模型：
/// 封装某年某月某一日在图库中的精选封面（收藏优先 / 首张兜底）及照片总数。
struct DailyCoverItem: Identifiable, Hashable {
    var id: String { "\(year)-\(month)-\(day)" }
    let year: Int
    let month: Int
    let day: Int
    let startDate: Date
    let endDate: Date
    let photoCount: Int
    let coverAsset: PHAsset?

    var hasPhotos: Bool {
        photoCount > 0 && coverAsset != nil
    }

    static func == (lhs: DailyCoverItem, rhs: DailyCoverItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.photoCount == rhs.photoCount &&
        lhs.coverAsset?.localIdentifier == rhs.coverAsset?.localIdentifier
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Year Book Spine Palette
/// 年份相册书本预设高明度主题配色
enum YearBookSpinePalette: String, CaseIterable, Codable, Identifiable {
    case periwinkle
    case blush
    case mint
    case sky
    case lavender
    case peach
    case butter
    case ivory

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = YearBookSpinePalette(rawValue: raw) ?? .periwinkle
    }

    /// 根据年份自动分配默认配色，确保相邻年份色彩明快且区分明显
    static func defaultPalette(for year: Int) -> YearBookSpinePalette {
        let cases = YearBookSpinePalette.allCases
        let index = abs(year) % cases.count
        return cases[index]
    }
}

// MARK: - Year Book Customization
/// 单年份相册书本的自定义外观配置（封面照片 + 书本配色）
struct YearBookCustomization: Codable, Equatable {
    var spineColorID: String
    var customCoverAssetID: String?
}
