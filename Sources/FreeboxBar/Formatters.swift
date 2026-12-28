import Foundation

enum Fmt {
    private static func number(_ v: Double, digits: Int) -> String {
        v.formatted(.number.precision(.fractionLength(digits)))
    }

    /// Débit en bits/s, lisible : « 12,3 Mb/s ».
    static func bits(_ bps: Double) -> String {
        switch bps {
        case ..<1_000: "\(number(bps, digits: 0)) b/s"
        case ..<1_000_000: "\(number(bps / 1e3, digits: 0)) kb/s"
        case ..<1_000_000_000: "\(number(bps / 1e6, digits: bps < 1e8 ? 1 : 0)) Mb/s"
        default: "\(number(bps / 1e9, digits: 2)) Gb/s"
        }
    }

    /// Version courte pour la barre de menus : « 12,3M ».
    static func compactBits(_ bps: Double) -> String {
        switch bps {
        case ..<1_000: "\(number(bps, digits: 0))"
        case ..<1_000_000: "\(number(bps / 1e3, digits: 0))k"
        case ..<1_000_000_000: "\(number(bps / 1e6, digits: bps < 1e7 ? 1 : 0))M"
        default: "\(number(bps / 1e9, digits: 2))G"
        }
    }

    static func bytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .decimal)
    }

    static func duration(_ seconds: Int) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = switch seconds {
        case 86_400...: [.day, .hour]
        case 3_600...: [.hour, .minute]
        default: [.minute, .second]
        }
        f.unitsStyle = .abbreviated
        return f.string(from: TimeInterval(seconds)) ?? "\(seconds) s"
    }
}
