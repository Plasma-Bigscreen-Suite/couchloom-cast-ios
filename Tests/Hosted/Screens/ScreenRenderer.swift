import SwiftUI
import Testing
import UIKit

/// Renders a screen as PNG files: iPhone and iPad size, light and dark, the default and the largest
/// text. CI keeps them as the artifact `files-screens`; nothing compares pixels (docs/CI.md).
///
/// A feature adds a file `<Area>Screens.swift` beside this one with one test per screen:
///
///     @MainActor @Suite struct QueueScreens {
///         @Test func queue() async throws { try await ScreenRenderer.render("queue", QueueScreen(…)) }
///     }
@MainActor enum ScreenRenderer {
    struct Variant: Hashable, CaseIterable {
        var device: Device
        var style: UIUserInterfaceStyle
        var text: UIContentSizeCategory

        enum Device: String, CaseIterable {
            case iphone, ipad

            var size: CGSize {
                switch self {
                case .iphone: CGSize(width: 393, height: 852)
                case .ipad: CGSize(width: 1024, height: 1366)
                }
            }
        }

        static let allCases = Device.allCases.flatMap { device in
            [UIUserInterfaceStyle.light, .dark].flatMap { style in
                [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge].map { text in
                    Variant(device: device, style: style, text: text)
                }
            }
        }

        var name: String {
            "\(device.rawValue)-\(style == .dark ? "dark" : "light")-\(text == .large ? "default" : "largest")"
        }
    }

    /// Where the files go: SCREENS_DIR, or the temporary folder when a developer runs the tests.
    static let folder = URL(
        fileURLWithPath: ProcessInfo.processInfo.environment["SCREENS_DIR"] ?? NSTemporaryDirectory() + "screens")

    @discardableResult static func render(_ name: String, _ view: some View) async throws -> [Variant: Data] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [Variant: Data] = [:]
        for variant in Variant.allCases {
            let data = try await png(view, variant)
            try data.write(to: folder.appendingPathComponent("\(name)-\(variant.name).png"))
            files[variant] = data
        }
        // A screen that ignores dark mode or the text size, or did not draw at all, looks the same.
        for device in Variant.Device.allCases {
            let all = files.filter { $0.key.device == device }.map(\.value)
            #expect(Set(all).count == all.count, "\(name) on \(device): two variants look the same")
        }
        return files
    }

    private static func png(_ view: some View, _ variant: Variant) async throws -> Data {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: variant.device.size)
        window.traitOverrides.userInterfaceStyle = variant.style
        window.traitOverrides.preferredContentSizeCategory = variant.text
        window.traitOverrides.horizontalSizeClass = variant.device == .ipad ? .regular : .compact
        window.traitOverrides.verticalSizeClass = .regular
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }
        window.layoutIfNeeded()
        // The first tasks and appearances of the screen.
        try await Task.sleep(for: .milliseconds(100))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: variant.device.size, format: format).pngData { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }
}
