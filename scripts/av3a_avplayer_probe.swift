import AVFoundation
import Foundation

// Synthetic loopback media only. Never print URLs, error descriptions or paths.
guard CommandLine.arguments.count == 3,
      let url = URL(string: CommandLine.arguments[1]),
      url.host == "127.0.0.1",
      let seekSeconds = Double(CommandLine.arguments[2]) else {
    exit(64)
}

let started = Date()
let item = AVPlayerItem(asset: AVURLAsset(url: url))
let player = AVPlayer(playerItem: item)
var outcome = "timeout"
var completed = false
let observation = item.observe(\.status, options: [.initial, .new]) { item, _ in
    switch item.status {
    case .readyToPlay:
        if seekSeconds > 0 {
            player.seek(to: CMTime(seconds: seekSeconds, preferredTimescale: 44100),
                        toleranceBefore: .zero, toleranceAfter: .zero) { success in
                outcome = success ? "ready_seek" : "seek_cancelled"
                completed = true
            }
        } else {
            outcome = "ready"
            completed = true
        }
    case .failed:
        outcome = "failed"
        if let error = item.error as NSError? {
            print("native_error_code=\(error.code)")
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                print("native_underlying_code=\(underlying.code)")
            }
        }
        completed = true
    default: break
    }
}

let deadline = Date().addingTimeInterval(25)
while !completed && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
}
print("native_outcome=\(outcome) elapsed_ms=\(Int(Date().timeIntervalSince(started) * 1000)) seek_seconds=\(Int(seekSeconds))")
observation.invalidate()
player.replaceCurrentItem(with: nil)
exit(0) // A measured failure is diagnostic evidence, not a failed test harness.
