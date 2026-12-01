import Foundation
import CoreVideo
import CoreImage
import CoreMedia
import ReplayKit
import UIKit

/// 投屏安全边距（像素，基于 848x480 的目标画布）。
/// 九号 5 寸仪表顶部会叠一块状态区（信号/电量/时间），把画面内容避开它。
struct CastInsets {
    var top: Int
    var bottom: Int
    var left: Int
    var right: Int

    static let `default` = CastInsets(top: 48, bottom: 0, left: 0, right: 0)
}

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
    private let insets: CastInsets
    private let ciContext = CIContext(options: nil)
    private let lock = NSLock()
    private var destBuffers: [CVPixelBuffer] = []
    private var destIndex = 0
    private var latestBuffer: CVPixelBuffer?
    private var running = false
    private(set) var failureMessage = ""

    init(width: Int, height: Int, insets: CastInsets = .default) {
        self.width = width
        self.height = height
        self.insets = insets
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

        // 可用区域 = 目标尺寸扣掉安全边距（顶部状态区等遮挡）
        let top = max(0, min(insets.top, height - 32))
        let bottom = max(0, min(insets.bottom, height - 32 - top))
        let left = max(0, min(insets.left, width - 32))
        let right = max(0, min(insets.right, width - 32 - left))
        let availW = width - left - right
        let availH = height - top - bottom
        let srcImage = CIImage(cvPixelBuffer: src)
        let ext = srcImage.extent

        // 等比缩放到可用区域（aspect-fit，不裁内容），居中放进可用区
        let scale = min(CGFloat(availW) / ext.width, CGFloat(availH) / ext.height)
        var ci = srcImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let e = ci.extent
        let tx = CGFloat(left) + (CGFloat(availW) - e.width) / 2 - e.minX
        // CoreImage 原点在左下：顶部留白对应 y 从 bottom 起
        let ty = CGFloat(bottom) + (CGFloat(availH) - e.height) / 2 - e.minY
        ci = ci.transformed(by: CGAffineTransform(translationX: tx, y: ty))

        // 先把整块 buffer 涂黑（安全区留黑），再画缩放后的画面
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        let composed = ci.compositingOverImage(black)
        ciContext.render(composed, to: dest,
                         bounds: CGRect(x: 0, y: 0, width: width, height: height),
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
