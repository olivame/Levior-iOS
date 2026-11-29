import Foundation

/// 0ms offline Chinese cities, CBDs, stations & landmarks index (1:1 port of Android `ChinaOfflineGazetteer`)
/// so cross-city jumping and common landmark search respond instantly even with zero key or poor network.
enum ChinaOfflineGazetteer {
    private struct Entry {
        let name: String
        let aliases: String
        let address: String
        let category: String
        let latWgs84: Double
        let lonWgs84: Double
    }

    private static let entries: [Entry] = [
        Entry(name: "北京市中心 · 天安门", aliases: "北京 beijing 天安门广场 故宫", address: "北京市 · 东城区", category: "地标", latWgs84: 39.90872, lonWgs84: 116.39748),
        Entry(name: "北京国贸 CBD", aliases: "北京 beijing guomao 国贸 朝阳", address: "北京市 · 朝阳区", category: "商圈", latWgs84: 39.90919, lonWgs84: 116.46184),
        Entry(name: "北京中关村", aliases: "北京 beijing zhongguancun 中关村 海淀", address: "北京市 · 海淀区", category: "商圈", latWgs84: 39.98342, lonWgs84: 116.31683),
        Entry(name: "北京南站", aliases: "北京 beijing nan 火车站 高铁站", address: "北京市 · 丰台区", category: "火车站", latWgs84: 39.86504, lonWgs84: 116.37896),
        Entry(name: "北京首都国际机场", aliases: "北京 beijing airport 机场 首都机场", address: "北京市 · 顺义区", category: "机场", latWgs84: 40.07986, lonWgs84: 116.60311),
        Entry(name: "上海市中心 · 人民广场", aliases: "上海 shanghai 人民广场", address: "上海市 · 黄浦区", category: "地标", latWgs84: 31.23042, lonWgs84: 121.47370),
        Entry(name: "上海陆家嘴", aliases: "上海 陆家嘴 东方明珠 浦东", address: "上海市 · 浦东新区", category: "商圈", latWgs84: 31.23969, lonWgs84: 121.49976),
        Entry(name: "上海外滩", aliases: "上海 外滩 南京路", address: "上海市 · 黄浦区", category: "地标", latWgs84: 31.24022, lonWgs84: 121.49050),
        Entry(name: "上海虹桥火车站", aliases: "上海 虹桥 火车站 高铁站", address: "上海市 · 闵行区", category: "火车站", latWgs84: 31.19412, lonWgs84: 121.32049),
        Entry(name: "广州市中心 · 珠江新城", aliases: "广州 guangzhou 珠江新城 天河", address: "广东省 · 广州市 · 天河区", category: "商圈", latWgs84: 23.11926, lonWgs84: 113.32121),
        Entry(name: "广州塔", aliases: "广州 小蛮腰 海珠", address: "广东省 · 广州市 · 海珠区", category: "地标", latWgs84: 23.10641, lonWgs84: 113.32446),
        Entry(name: "广州南站", aliases: "广州 火车站 高铁站", address: "广东省 · 广州市 · 番禺区", category: "火车站", latWgs84: 22.98889, lonWgs84: 113.26905),
        Entry(name: "深圳市中心 · 福田 CBD", aliases: "深圳 shenzhen 福田 市民中心", address: "广东省 · 深圳市 · 福田区", category: "商圈", latWgs84: 22.54310, lonWgs84: 114.05787),
        Entry(name: "深圳南山科技园", aliases: "深圳 南山 科技园 腾讯", address: "广东省 · 深圳市 · 南山区", category: "商圈", latWgs84: 22.54050, lonWgs84: 113.95290),
        Entry(name: "深圳北站", aliases: "深圳 火车站 高铁站", address: "广东省 · 深圳市 · 龙华区", category: "火车站", latWgs84: 22.60972, lonWgs84: 114.02911),
        Entry(name: "杭州市中心 · 西湖", aliases: "杭州 hangzhou 西湖 湖滨", address: "浙江省 · 杭州市 · 西湖区", category: "地标", latWgs84: 30.25906, lonWgs84: 120.14873),
        Entry(name: "杭州东站", aliases: "杭州 火车站 高铁站", address: "浙江省 · 杭州市 · 上城区", category: "火车站", latWgs84: 30.29100, lonWgs84: 120.21290),
        Entry(name: "成都市中心 · 春熙路", aliases: "成都 chengdu 春熙路 太古里 天府广场", address: "四川省 · 成都市 · 锦江区", category: "商圈", latWgs84: 30.65735, lonWgs84: 104.07938),
        Entry(name: "成都东站", aliases: "成都 火车站 高铁站", address: "四川省 · 成都市 · 成华区", category: "火车站", latWgs84: 30.62957, lonWgs84: 104.14155),
        Entry(name: "重庆市中心 · 解放碑", aliases: "重庆 chongqing 解放碑 洪崖洞", address: "重庆市 · 渝中区", category: "地标", latWgs84: 29.55712, lonWgs84: 106.57707),
        Entry(name: "武汉市中心 · 江汉路", aliases: "武汉 wuhan 江汉路 光谷 黄鹤楼", address: "湖北省 · 武汉市 · 江汉区", category: "商圈", latWgs84: 30.58012, lonWgs84: 114.28965),
        Entry(name: "南京市中心 · 新街口", aliases: "南京 nanjing 新街口 夫子庙", address: "江苏省 · 南京市 · 秦淮区", category: "商圈", latWgs84: 32.04180, lonWgs84: 118.78413),
        Entry(name: "西安市中心 · 钟楼", aliases: "西安 xian 钟楼 大雁塔", address: "陕西省 · 西安市 · 碑林区", category: "地标", latWgs84: 34.25943, lonWgs84: 108.94704),
        Entry(name: "长沙市中心 · 五一广场", aliases: "长沙 changsha 五一广场 橘子洲 国金中心 IFS", address: "湖南省 · 长沙市 · 芙蓉区", category: "商圈", latWgs84: 28.19560, lonWgs84: 112.97650),
        Entry(name: "长沙南站", aliases: "长沙 火车站 高铁站", address: "湖南省 · 长沙市 · 雨花区", category: "火车站", latWgs84: 28.14697, lonWgs84: 113.06535),
        Entry(name: "天津市中心 · 滨江道", aliases: "天津 tianjin 滨江道 天津之眼", address: "天津市 · 和平区", category: "商圈", latWgs84: 39.12352, lonWgs84: 117.19937),
        Entry(name: "苏州市中心 · 观前街", aliases: "苏州 suzhou 观前街 金鸡湖", address: "江苏省 · 苏州市 · 姑苏区", category: "商圈", latWgs84: 31.31141, lonWgs84: 120.62120),
        Entry(name: "郑州市中心 · 二七广场", aliases: "郑州 zhengzhou 二七广场", address: "河南省 · 郑州市 · 二七区", category: "地标", latWgs84: 34.75246, lonWgs84: 113.66541),
        Entry(name: "青岛市中心 · 五四广场", aliases: "青岛 qingdao 五四广场 栈桥", address: "山东省 · 青岛市 · 市南区", category: "地标", latWgs84: 36.06378, lonWgs84: 120.38068),
        Entry(name: "厦门市中心 · 中山路", aliases: "厦门 xiamen 中山路 鼓浪屿", address: "福建省 · 厦门市 · 思明区", category: "地标", latWgs84: 24.45354, lonWgs84: 118.08190),
        Entry(name: "济南市中心 · 泉城广场", aliases: "济南 jinan 泉城广场 趵突泉", address: "山东省 · 济南市 · 历下区", category: "地标", latWgs84: 36.66123, lonWgs84: 117.02116),
        Entry(name: "合肥市中心 · 淮河路", aliases: "合肥 hefei 淮河路 天鹅湖", address: "安徽省 · 合肥市 · 庐阳区", category: "商圈", latWgs84: 31.86390, lonWgs84: 117.28304),
        Entry(name: "福州市中心 · 三坊七巷", aliases: "福州 fuzhou 三坊七巷", address: "福建省 · 福州市 · 鼓楼区", category: "地标", latWgs84: 26.08220, lonWgs84: 119.29650),
        Entry(name: "昆明市中心 · 南屏街", aliases: "昆明 kunming 南屏街 滇池", address: "云南省 · 昆明市 · 五华区", category: "商圈", latWgs84: 25.03772, lonWgs84: 102.71225),
        Entry(name: "大连市中心 · 星海广场", aliases: "大连 dalian 星海广场", address: "辽宁省 · 大连市 · 沙河口区", category: "地标", latWgs84: 38.88255, lonWgs84: 121.58821),
        Entry(name: "沈阳市中心 · 中街", aliases: "沈阳 shenyang 中街 故宫", address: "辽宁省 · 沈阳市 · 沈河区", category: "商圈", latWgs84: 41.80271, lonWgs84: 123.46118),
        Entry(name: "哈尔滨市中心 · 中央大街", aliases: "哈尔滨 haerbin 中央大街 冰雪大世界", address: "黑龙江省 · 哈尔滨市 · 道里区", category: "地标", latWgs84: 45.77322, lonWgs84: 126.62039),
        Entry(name: "南昌市中心 · 八一广场", aliases: "南昌 nanchang 八一广场 滕王阁", address: "江西省 · 南昌市 · 东湖区", category: "地标", latWgs84: 28.67410, lonWgs84: 115.90440),
        Entry(name: "南宁市中心 · 朝阳广场", aliases: "南宁 nanning 朝阳广场", address: "广西 · 南宁市 · 兴宁区", category: "商圈", latWgs84: 22.81700, lonWgs84: 108.32000),
        Entry(name: "贵阳市中心 · 喷水池", aliases: "贵阳 guiyang 喷水池 甲秀楼", address: "贵州省 · 贵阳市 · 云岩区", category: "商圈", latWgs84: 26.58671, lonWgs84: 106.71348),
        Entry(name: "海口市中心 · 骑楼老街", aliases: "海口 haikou 骑楼", address: "海南省 · 海口市 · 龙华区", category: "地标", latWgs84: 20.04422, lonWgs84: 110.34222),
        Entry(name: "三亚市中心 · 三亚湾", aliases: "三亚 sanya 亚龙湾 海棠湾", address: "海南省 · 三亚市 · 天涯区", category: "地标", latWgs84: 18.25285, lonWgs84: 109.51191),
        Entry(name: "香港中环", aliases: "香港 hongkong 中环 维多利亚港 尖沙咀", address: "香港特别行政区 · 中西区", category: "商圈", latWgs84: 22.28194, lonWgs84: 114.15806),
        Entry(name: "澳门大三巴", aliases: "澳门 macau 大三巴 氹仔", address: "澳门特别行政区", category: "地标", latWgs84: 22.19741, lonWgs84: 113.54083),
        Entry(name: "台北 101", aliases: "台北 taipei 101 西门町", address: "台湾省 · 台北市 · 信义区", category: "地标", latWgs84: 25.03396, lonWgs84: 121.56447)
    ]

    static func match(query: String, biasCenter: GeoPoint?) -> [GeocodedPlace] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2 else { return [] }
        return entries
            .filter { e in
                e.name.lowercased().contains(q) ||
                e.aliases.lowercased().contains(q) ||
                e.address.lowercased().contains(q)
            }
            .map { e in
                let pt = GeoPoint(latitude: e.latWgs84, longitude: e.lonWgs84, system: .wgs84)
                return GeocodedPlace(
                    id: "offline_\(e.name)",
                    name: e.name,
                    address: e.address,
                    category: e.category,
                    point: pt,
                    distanceMeters: biasCenter.map { CoordinateConverter.distanceMeters($0, pt) },
                    source: "离线词典"
                )
            }
            .sorted { ($0.distanceMeters ?? .greatestFiniteMagnitude) < ($1.distanceMeters ?? .greatestFiniteMagnitude) }
            .prefix(6)
            .map { $0 }
    }
}
