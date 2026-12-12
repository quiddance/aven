import Foundation

public enum OnboardingResources {
    public static func image(_ name: String) -> URL? {
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("Aven_AvenKit.bundle")
        let bundle = packaged.flatMap { Bundle(url: $0) } ?? Bundle.module
        return bundle.url(forResource: name, withExtension: "png", subdirectory: "Resources/Onboarding")
    }
}
