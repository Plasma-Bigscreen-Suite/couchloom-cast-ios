import CouchloomUI
import Testing

@MainActor @Suite(.serialized) struct ShellScreens {
    @Test func welcome() async throws {
        let files = try await ScreenRenderer.render("welcome", WelcomeView())
        #expect(files.count == 8)
    }
}
