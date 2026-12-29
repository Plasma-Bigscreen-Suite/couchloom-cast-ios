import SwiftUI

/// Leaves a sheet.
struct CloseButton: ToolbarContent {
    var title = "Close"
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button(title, action: action) }
    }
}
