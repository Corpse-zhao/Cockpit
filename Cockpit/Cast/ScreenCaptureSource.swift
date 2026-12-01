import Foundation
import CoreVideo
import CoreImage
import CoreMedia
import ReplayKit
import UIKit

/// 右上角 P 挡遮挡区的柔化配置。
/// 九号 5 寸仪表固件在右上角叠一块挡位/状态卡片，盖住表盘 100–140 那段。
struct AvoidConfig {
    var enabled: Bool
    var strength: Double   // 高斯模糊半径

    static let `default` = AvoidConfig(enabled: true, strength: 26)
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
    private let avoid: AvoidConfig
    private let ciContext = CIContext(options: nil)
    private let lock = NSLock()
    private var destBuffers: [CVPixelBuffer] = []
    private var destIndex = 0
    private var latestBuffer: CVPixelBuffer?
    private var running = false
    private(set) var failureMessage = ""

    init(width: Int, height: Int, avoid: AvoidConfig = .default) {
        self.width = width
        self.height = height
        self.avoid = avoid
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

        // 整屏铺满（aspect-fill），不缩放留黑：读数位置保持原样
        let scale = max(CGFloat(width) / ext.width, CGFloat(height) / ext.height)
        var ci = srcImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let e = ci.extent
        ci = ci.transformed(by: CGAffineTransform(
            translationX: CGFloat(width) / 2 - e.midX,
            y: CGFloat(height) / 2 - e.midY))
        ci = ci.cropped(to: frame)

        var composed = ci
        if avoid.enabled {
            // 右上角仪表固件 P 挡卡片遮挡区：按实拍换算 x669-848、y34-262。
            // CoreImage 原点左下，转成 y = (height-262) .. (height-34)。
            // 对该区做高斯柔化 + 横向渐变遮罩，让表盘右上弧段渐隐到背景，
            // 三个读数（速度/功率/电压都在 x<669）完整保留，不突兀。
            let topPx = CGFloat(height - 262)
            let blockH = CGFloat(262 - 34)
            let x0 = CGFloat(660)
            let blockW = CGFloat(width) - x0
            let rect = CGRect(x: x0, y: topPx, width: blockW, height: blockH)

            let blurred = ci.applyingFilter("CIGaussianBlur",
                                            parameters: [kCIInputRadiusKey: avoid.strength])
            guard let grad = CIFilter(name: "CILinearGradient") else { return }
            grad.setValue(CIVector(x: x0, y: 0), forKey: "inputPoint0")
            grad.setValue(CIVector(x: x0 + blockW * 0.45, y: 0), forKey: "inputPoint1")
            grad.setValue(CIColor.black, forKey: "inputColor0")
            grad.setValue(CIColor.white, forKey: "inputColor1")
            let mask = (grad.outputImage ?? CIImage.empty()).cropped(to: rect)
            guard let blend = CIFilter(name: "CIBlendWithMask") else { return }
            blend.setValue(blurred, forKey: kCIInputImageKey)
            blend.setValue(ci, forKey: kCIInputBackgroundImageKey)
            blend.setValue(mask, forKey: kCIInputMaskImageKey)
            composed = (blend.outputImage ?? ci).cropped(to: frame)
        }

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
