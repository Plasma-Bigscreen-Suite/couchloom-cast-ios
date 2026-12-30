import SwiftUI

// The keyboards of iOS; on the Mac, where only the package's tests run, there is nothing to choose.
extension View {
    func addressKeyboard() -> some View {
        #if os(iOS)
            keyboardType(.URL).textInputAutocapitalization(.never)
        #else
            self
        #endif
    }

    func codeKeyboard() -> some View {
        #if os(iOS)
            keyboardType(.asciiCapable).textInputAutocapitalization(.characters)
        #else
            self
        #endif
    }
}
