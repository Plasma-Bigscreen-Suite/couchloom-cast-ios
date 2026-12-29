import CouchloomProtocol

/// Folds the TV's events into its snapshot.
enum SnapshotReducer {
    enum Result: Equatable {
        case updated(Snapshot)
        /// News about a cast. In the snapshot only the revision moves on.
        case command(Snapshot, CommandUpdate)
        /// Already in the snapshot.
        case ignored
        /// Something was missed: a new snapshot is needed.
        case gap
        case revoked
    }

    static func reduce(_ snapshot: Snapshot, _ event: Event) -> Result {
        // It comes with the revision there already is.
        if case .revoked = event.change { return .revoked }
        guard event.sessionID == nil || event.sessionID == snapshot.sessionID else { return .gap }
        guard event.revision > snapshot.revision else { return .ignored }
        guard event.revision == snapshot.revision + 1 else { return .gap }
        var next = snapshot
        next.revision = event.revision
        switch event.change {
        case .nowPlaying(let playing): next.nowPlaying = playing
        case .queue(let queue): next.queue = queue
        case .request(let change):
            let index = next.requests.firstIndex { $0.requestID == change.requestID }
            switch (change.state == "pending" ? change.request : nil, index) {
            case (let request?, let index?): next.requests[index] = request
            case (let request?, nil): next.requests.append(request)
            case (nil, let index?): next.requests.remove(at: index)
            case (nil, nil): break
            }
        case .command(let change):
            return .command(next, CommandUpdate(change: change, revision: event.revision))
        case .photos(let photos): next.photos = photos
        case .mirror(let mirror): next.mirror = mirror
        case .transfer(let transfer):
            if let index = next.transfers.firstIndex(where: { $0.transferID == transfer.transferID }) {
                next.transfers[index] = transfer
            } else {
                next.transfers.append(transfer)
            }
        case .receiver(let receiver): next.receiver = receiver
        case .permissions(let permissions):
            next.you.permissions = permissions
            // An `assist` event follows when the permission was given; nothing does when it was taken.
            if !permissions.assistUse { next.assist = nil }
        case .textInput(let input): next.textInput = input
        case .assist(let assist): next.assist = assist
        case .revoked, .other: break
        }
        return .updated(next)
    }
}
