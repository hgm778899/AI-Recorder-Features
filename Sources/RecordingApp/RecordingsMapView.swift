import SwiftUI
import MapKit

/// 地图回顾：在地图上显示带位置标签的录音。
struct RecordingsMapView: View {
    @EnvironmentObject var store: RecordingStore
    @ObservedObject private var theme = Theme.shared

    private var located: [RecordingStore.Recording] {
        store.recordings.filter { $0.locationLat != nil && $0.locationLon != nil }
    }

    var body: some View {
        Map {
            ForEach(located) { rec in
                Marker(rec.title, systemImage: "mic.fill",
                       coordinate: CLLocationCoordinate2D(latitude: rec.locationLat ?? 0,
                                                          longitude: rec.locationLon ?? 0))
                .tint(theme.accent)
            }
        }
        .overlay(alignment: .top) {
            if located.isEmpty {
                Text("还没有带位置的录音 · 在播放页点📍打标签")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.text())
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.top, 12)
            }
        }
    }
}
