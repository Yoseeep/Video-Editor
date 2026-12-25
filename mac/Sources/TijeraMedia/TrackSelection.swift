import AVFoundation

enum TrackSelection {
    static func choose(_ tracks: [(id: CMPersistentTrackID, enabled: Bool)], groups: [[CMPersistentTrackID]]) -> [CMPersistentTrackID] { tracks.map(\.id) }
}
