import Foundation

/// Lays the speech meter's frequency bands around a circle for the recording indicator.
public enum WaveformRing {
    /// One value from 0 to 1 for each bar, clockwise from the top. The bands run once around the
    /// circle from low to high, so each part of the ring follows its own range of pitch. Bars
    /// between two bands blend them, and the highest band blends back into the lowest at the top.
    public static func levels(bands: [Double], bars: Int) -> [Double] {
        guard bars > 0, !bands.isEmpty else { return Array(repeating: 0, count: max(0, bars)) }
        return (0..<bars).map { bar in
            let position = Double(bar) / Double(bars) * Double(bands.count)
            let lower = Int(position) % bands.count
            let upper = (lower + 1) % bands.count
            let blend = position - position.rounded(.down)
            return min(1, max(0, bands[lower] * (1 - blend) + bands[upper] * blend))
        }
    }
}
