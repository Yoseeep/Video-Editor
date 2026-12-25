import AVFoundation

/// Elige las pistas que sonarían y se verían en cualquier reproductor.
///
/// Algunos vídeos guardan versiones alternativas de lo mismo, como el sonido espacial de los iPhone junto al estéreo.
/// Usarlas todas duplicaría el sonido. Las pistas independientes sí se mezclan.
enum TrackSelection {
    static func tracks(of asset: AVAsset, _ type: AVMediaType) async throws -> [AVAssetTrack] {
        let all = try await asset.loadTracks(withMediaType: type)
        guard all.count > 1 else { return all }
        var states: [(id: CMPersistentTrackID, enabled: Bool)] = []
        for track in all { states.append((track.trackID, try await track.load(.isEnabled))) }
        let groups = try await asset.load(.trackGroups).map { $0.trackIDs.map(\.int32Value) }
        let chosen = choose(states, groups: groups)
        return all.filter { chosen.contains($0.trackID) }
    }

    static func choose(_ tracks: [(id: CMPersistentTrackID, enabled: Bool)], groups: [[CMPersistentTrackID]]) -> [CMPersistentTrackID] {
        let enabled = tracks.filter(\.enabled).map(\.id)
        // Si todas están desactivadas, mejor la primera que ninguna.
        guard !enabled.isEmpty else { return tracks.prefix(1).map(\.id) }
        return enabled.filter { id in
            groups.filter { $0.contains(id) }.allSatisfy { group in enabled.first(where: group.contains) == id }
        }
    }
}
