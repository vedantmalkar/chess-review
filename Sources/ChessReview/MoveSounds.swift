import AVFoundation
import Foundation

enum AppResources {
    static let bundle: Bundle = {
        let container = Bundle.main.url(forResource: "ChessReview_ChessReview", withExtension: "bundle")
        return container.flatMap(Bundle.init(url:)) ?? Bundle.module
    }()

    static func url(_ name: String, extension type: String) -> URL? {
        bundle.url(forResource: name, withExtension: type, subdirectory: "Resources")
    }
}

@MainActor
final class MoveSounds {
    private lazy var move = player(named: "Move")
    private lazy var capture = player(named: "Capture")

    func play(capture: Bool) {
        let player = capture ? self.capture : move
        player?.currentTime = 0
        player?.play()
    }

    private func player(named name: String) -> AVAudioPlayer? {
        guard let url = AppResources.url(name, extension: "wav"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.prepareToPlay()
        return player
    }
}
