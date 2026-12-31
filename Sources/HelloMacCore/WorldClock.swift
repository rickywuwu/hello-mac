import Foundation

/// 同一瞬间的三个当地时间，日期与时差统一以北京为基准。
public struct WorldClockReading: Identifiable {
    public let city: String
    public let region: String
    public let hour: Int
    public let minute: Int
    public let time: String
    public let date: String
    public let dayOffset: Int
    public let hourOffset: Int
    public var id: String { city }

    private static let zones = [
        (city: "北京", region: "中国", zone: TimeZone(identifier: "Asia/Shanghai")!),
        (city: "首尔", region: "韩国", zone: TimeZone(identifier: "Asia/Seoul")!),
        (city: "洛杉矶", region: "美西", zone: TimeZone(identifier: "America/Los_Angeles")!)
    ]

    public static func readings(at now: Date) -> [Self] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zones[0].zone
        let reference = calendar.timeZone.secondsFromGMT(for: now)
        return zones.map { location in
            let offset = location.zone.secondsFromGMT(for: now) - reference
            // 用同一日历比较当地墙上时间，避免跨年或夏令时切换时误判日期。
            let local = now.addingTimeInterval(TimeInterval(offset))
            let day = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                              to: calendar.startOfDay(for: local)).day!
            let hour = calendar.component(.hour, from: local)
            let minute = calendar.component(.minute, from: local)
            let weekday = ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: local) - 1]
            let date = "\(calendar.component(.month, from: local))月\(calendar.component(.day, from: local))日 周\(weekday)"
            return Self(city: location.city, region: location.region, hour: hour, minute: minute,
                        time: String(format: "%02d:%02d", hour, minute), date: date,
                        dayOffset: day, hourOffset: offset / 3600)
        }
    }
}
