/// Seek bounds shared by AVKit's forward and backward Picture in Picture actions.
enum PictureInPictureSeek {
  static func isSupported(duration: Double, seekable: Bool) -> Bool {
    seekable && duration.isFinite && duration > 0
  }

  static func target(position: Double, duration: Double, interval: Double,
                     seekable: Bool) -> Double? {
    guard isSupported(duration: duration, seekable: seekable),
          position.isFinite, interval.isFinite else { return nil }
    return min(duration, max(0, position + interval))
  }
}
