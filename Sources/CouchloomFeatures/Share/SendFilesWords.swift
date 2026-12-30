import CouchloomClient
import CouchloomShare
import Foundation

/// What Send a file says, in the Android app's words.
public enum SendFilesWords {
    /// "Video  ·  1.2 GB".
    public static func about(_ mime: String?, size: Int64?) -> String {
        let kind =
            switch mime?.split(separator: "/").first {
            case "image": "Photo"
            case "video": "Video"
            case "audio": "Audio"
            default: "File"
            }
        return "\(kind)  ·  \(self.size(size))"
    }

    static func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "Unknown size" }
        let amount = Double(bytes)
        return switch bytes {
        case (1 << 30)...: String(format: "%.1f GB", amount / Double(1 << 30))
        case (1 << 20)...: String(format: "%.0f MB", amount / Double(1 << 20))
        case 1024...: String(format: "%.0f KB", amount / 1024)
        default: "\(bytes) B"
        }
    }

    public static func label(_ stage: SendFilesModel.Stage) -> String {
        switch stage {
        case .preparing: "Preparing"
        case .sending: "Sending to TV"
        case .checking: "The TV is checking the file"
        case .ready: "Ready on the TV"
        case .failed: "Not sent"
        case .canceled: "Canceled"
        }
    }

    public static func percent(_ share: Double) -> String { "\(Int(share * 100))%" }

    /// `sent`: how much of it the TV had, 0 to 1.
    static func failure(_ failure: SendFailure, sent: Double) -> String {
        guard case .upload(let error) = failure else { return ShareRefusal.unreadable.sentence }
        return switch error {
        case .empty: "This file is empty."
        case .sourceUnavailable:
            sent == 0
                ? "The file is no longer available on this phone." : "The file changed or was removed while sending."
        case .rejected: "The TV couldn’t play this file."
        case .receiver(let error): self.failure(error, sent: sent)
        }
    }

    private static func failure(_ error: ReceiverError, sent: Double) -> String {
        switch error.code {
        case .tooLarge?: return "The TV doesn’t have enough space for this file."
        case .unavailable?: return "The TV is low on space or busy. Try again later."
        case .forbidden?: return "This phone can’t send files to this TV."
        case .some: return error.sentence
        case nil: break
        }
        if sent == 0 { return "Couldn’t reach the TV." }
        return sent < 1
            ? "The connection dropped at \(percent(sent))." : "The TV is still checking the file. Try again."
    }
}
