import Foundation
import CoreVideo
import CoreImage
import CoreMedia
import ReplayKit
import UIKit

/// ReplayKit 整屏抓帧源。
///
/// 把 Cockpit 当前屏幕（仪表 / 数据台 / 设置，任何 SwiftUI 页面）按投屏目标尺寸
/// 缩放后交出最新帧。界面代码一行不用改——手机上显示什么，仪表上就是什么。
///
/// 线程模型：startCapture 的回调用 CIContext 渲染到预分配的 5 块缓冲，latestFrame()
/// 供发送线程轮询；池太小会在编码器读得慢时覆盖正在读的那块（仪表上"闪一下"）。
final class ScreenCaptureSource {
    private let width: Int
    private let height: Int
    private let ciContext = CIContext(options: nil)
    private let lock = NSLock()
    private var destBuffers: [CVPixelBuffer] = []
    private var destIndex = 0
    private var latestBuffer: CVPixelBuffer?
    private var running = false
    private(set) var failureMessage = ""

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    var isRunning: Bool { running }

    func start() {
        guard !running else { return }
        guard RPScreenRecorder.shared().isAvailable else {
            failureMessage = "当前设备不支持屏幕捕获（模拟器或系统限制）"
            Diag.log("ReplayKit 不可用")
            return
        }
        destBuffers = (0..<5).compactMap { _ in
            FrameRenderer.makeBuffer(width: width, height: height)
        }
        guard !destBuffers.isEmpty else {
            failureMessage = "目标帧缓冲创建失败"
            return
        }
        failureMessage = ""
        running = true
        RPScreenRecorder.shared().startCapture { [weak self] sampleBuffer, type, error in
            guard let self, self.running else { return }
            if let error {
                Diag.log("ReplayKit 抓屏回调错误 \(error.localizedDescription)")
                return
            }
            guard type == .video,
                  let src = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            self.render(src)
        }
        Diag.log("ReplayKit 整屏抓帧启动 → \(width)x\(height)")
    }

    private func render(_ src: CVPixelBuffer) {
        lock.lock()
        defer { lock.unlock() }
        destIndex = (destIndex + 1) % destBuffers.count
        let dest = destBuffers[destIndex]

        let srcImage = CIImage(cvPixelBuffer: src)
        let ext = srcImage.extent
        let frame = CGRect(x: 0, y: 0, width: width, height: height)

        // 完整显示（aspect-fit）：手机 19.5:9 不硬塞进 848x480(1.77:1)，
        // 否则左右被裁掉、速度表盘缺一块（实拍反馈"尺寸不对"）。
        // 等比缩放后居中，上下留黑边——界面内容一字不裁。
        let scale = min(CGFloat(width) / ext.width, CGFloat(height) / ext.height)
        var ci = srcImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let e = ci.extent
        ci = ci.transformed(by: CGAffineTransform(
            translationX: CGFloat(width) / 2 - e.midX,
            y: CGFloat(height) / 2 - e.midY))

        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
            .cropped(to: frame)
        let composed = ci.composited(over: black).cropped(to: frame)

        ciContext.render(composed, to: dest, bounds: frame,
                         colorSpace: CGColorSpaceCreateDeviceRGB())
        latestBuffer = dest
    }

    /// 发送线程轮询：拿最新抓到的整屏帧
    func latestFrame() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return latestBuffer
    }

    func stop() {
        running = false
        lock.lock()
        latestBuffer = nil
        lock.unlock()
        if RPScreenRecorder.shared().isRecording {
            RPScreenRecorder.shared().stopCapture { error in
                if let error { Diag.log("ReplayKit 停止出错 \(error.localizedDescription)") }
            }
        }
        Diag.log("ReplayKit 整屏抓帧停止")
    }
}
