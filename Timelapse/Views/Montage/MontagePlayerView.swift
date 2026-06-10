//
//  MontagePlayerView.swift
//  Timelapse
//
//  Lecture fidèle du montage EXPORTÉ (avec ses transitions/morphing),
//  en boucle : AVPlayer pour le MP4, animation ImageIO pour le GIF —
//  contrairement à une preview reconstituée, on voit exactement le fichier.
//

import SwiftUI
import AVKit
import ImageIO
import UIKit

struct MontagePlayerView: View {
    let url: URL

    var body: some View {
        if url.pathExtension.lowercased() == "gif" {
            GIFPlayerView(url: url)
        } else {
            LoopingVideoPlayerView(url: url)
        }
    }
}

/// MP4 en boucle, sans contrôles ni son.
private struct LoopingVideoPlayerView: View {
    let url: URL
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                guard player == nil else { return }
                let queue = AVQueuePlayer()
                queue.isMuted = true
                looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
                queue.play()
                player = queue
            }
            .onDisappear {
                player?.pause()
            }
    }
}

/// GIF animé avec ses vrais délais par frame (CGAnimateImageDataWithBlock).
private struct GIFPlayerView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        if let data = try? Data(contentsOf: url) {
            CGAnimateImageDataWithBlock(data as CFData, nil) { [weak imageView] _, cgImage, stop in
                guard let imageView else {
                    stop.pointee = true
                    return
                }
                imageView.image = UIImage(cgImage: cgImage)
            }
        }
        return imageView
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {}
}
