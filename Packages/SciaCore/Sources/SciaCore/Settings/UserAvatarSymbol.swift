import Foundation

public enum UserAvatarSymbol: String, CaseIterable, Sendable {
    case person = "person.fill"
    case cat = "cat.fill"
    case dog = "dog.fill"
    case bird = "bird.fill"
    case fish = "fish.fill"
    case leaf = "leaf.fill"
    case flower = "camera.macro"
    case sun = "sun.max.fill"
    case moon = "moon.fill"
    case star = "star.fill"
    case heart = "heart.fill"
    case cup = "cup.and.saucer.fill"

    public var title: String {
        switch self {
        case .person: String(localized: "人物", bundle: .module)
        case .cat: String(localized: "猫", bundle: .module)
        case .dog: String(localized: "犬", bundle: .module)
        case .bird: String(localized: "鳥", bundle: .module)
        case .fish: String(localized: "魚", bundle: .module)
        case .leaf: String(localized: "葉", bundle: .module)
        case .flower: String(localized: "花", bundle: .module)
        case .sun: String(localized: "太陽", bundle: .module)
        case .moon: String(localized: "月", bundle: .module)
        case .star: String(localized: "星", bundle: .module)
        case .heart: String(localized: "ハート", bundle: .module)
        case .cup: String(localized: "カップ", bundle: .module)
        }
    }
}
