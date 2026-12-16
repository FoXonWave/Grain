import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

final class WallpaperRenderer: Sendable {
    static let shared = Task.detached(priority: .userInitiated) {
        guard let source = Bundle.main.url(forResource: "Wallpaper", withExtension: "metal") else {
            throw RenderError.metalUnavailable
        }
        return try await WallpaperRenderer(source: source)
    }

    private struct Parameters {
        let size: SIMD2<UInt32>
        let aspect: Float
        let chaos: Float
        let grain: Float
        let seed: Float
        let colorCount: UInt32
        let time: Float
        let grainSize: Float
        let grainDensity: Float
        let grainVariance: Float
        let grainLevelBlack: Float
        let grainLevelGamma: Float
        let grainLevelWhite: Float
    }

    enum RenderError: LocalizedError {
        case metalUnavailable
        case renderFailed
        case pngFailed

        var errorDescription: String? {
            switch self {
            case .metalUnavailable: "Не удалось запустить Metal."
            case .renderFailed: "Не удалось создать изображение."
            case .pngFailed: "Не удалось записать PNG."
            }
        }
    }

    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState
    private let meshPipeline: any MTLComputePipelineState
    private let detailPipeline: any MTLComputePipelineState

    init(source url: URL) async throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { throw RenderError.metalUnavailable }
        let options = MTLCompileOptions()
        options.mathMode = .safe
        options.mathFloatingPointFunctions = .precise
        let source = try String(contentsOf: url, encoding: .utf8)
        let library = try await device.makeLibrary(source: source, options: options)
        guard let kernel = library.makeFunction(name: "wallpaper"),
              let mesh = library.makeFunction(name: "wallpaperMesh"),
              let detail = library.makeFunction(name: "wallpaperDetail") else { throw RenderError.metalUnavailable }
        self.device = device
        self.queue = queue
        pipeline = try await device.makeComputePipelineState(function: kernel)
        meshPipeline = try await device.makeComputePipelineState(function: mesh)
        detailPipeline = try await device.makeComputePipelineState(function: detail)
    }

    func render(_ wallpaper: Wallpaper, size: PixelSize, aspect: Double, time: Float = 0,
                meshMaxEdge: Int? = nil) async throws -> CGImage {
        try Task.checkCancellation()
        guard (1...8192).contains(size.width), (1...8192).contains(size.height),
              (2...6).contains(wallpaper.colors.count) else { throw RenderError.renderFailed }
        let stride = size.width * 4
        let byteCount = stride * size.height
        guard let output = device.makeBuffer(length: byteCount, options: .storageModeShared),
              let command = queue.makeCommandBuffer(),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { throw RenderError.renderFailed }

        var parameters = Parameters(size: SIMD2(UInt32(size.width), UInt32(size.height)),
                                    aspect: Float(aspect), chaos: Float(wallpaper.chaos),
                                    grain: Float(wallpaper.grain), seed: Float(wallpaper.seed),
                                    colorCount: UInt32(wallpaper.colors.count), time: time,
                                    grainSize: Float(wallpaper.grainSize), grainDensity: Float(wallpaper.grainDensity),
                                    grainVariance: Float(wallpaper.grainVariance),
                                    grainLevelBlack: Float(wallpaper.grainLevelBlack),
                                    grainLevelGamma: Float(wallpaper.grainLevelGamma),
                                    grainLevelWhite: Float(wallpaper.grainLevelWhite))
        let palette = wallpaper.colors.map(\.rgb)
        if let meshMaxEdge, max(size.width, size.height) > meshMaxEdge {
            let meshSize = size.preview(maxEdge: meshMaxEdge)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                       width: meshSize.width,
                                                                       height: meshSize.height, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = [.shaderRead, .shaderWrite]
            guard let mesh = device.makeTexture(descriptor: descriptor),
                  let meshEncoder = command.makeComputeCommandEncoder() else { throw RenderError.renderFailed }
            meshEncoder.setTexture(mesh, index: 0)
            encode(meshEncoder, pipeline: meshPipeline, size: meshSize, parameters: &parameters, palette: palette)

            guard let detailEncoder = command.makeComputeCommandEncoder() else { throw RenderError.renderFailed }
            detailEncoder.setTexture(mesh, index: 0)
            detailEncoder.setBuffer(output, offset: 0, index: 0)
            encode(detailEncoder, pipeline: detailPipeline, size: size, parameters: &parameters)
        } else {
            guard let encoder = command.makeComputeCommandEncoder() else { throw RenderError.renderFailed }
            encoder.setBuffer(output, offset: 0, index: 0)
            encode(encoder, pipeline: pipeline, size: size, parameters: &parameters, palette: palette)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            command.addCompletedHandler { buffer in
                if buffer.status == .completed {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: buffer.error ?? RenderError.renderFailed)
                }
            }
            command.commit()
        }

        try Task.checkCancellation()
        let retained = Unmanaged.passRetained(output as AnyObject)
        guard let provider = CGDataProvider(dataInfo: retained.toOpaque(), data: output.contents(),
                                            size: byteCount, releaseData: { info, _, _ in
            if let info { Unmanaged<AnyObject>.fromOpaque(info).release() }
        }) else {
            retained.release()
            throw RenderError.renderFailed
        }
        guard let image = CGImage(width: size.width, height: size.height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: stride, space: colorSpace,
                                  bitmapInfo: [.byteOrder32Big, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)],
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else { throw RenderError.renderFailed }
        return image
    }

    private func encode(_ encoder: any MTLComputeCommandEncoder, pipeline: any MTLComputePipelineState,
                        size: PixelSize, parameters: inout Parameters, palette: [SIMD4<Float>] = []) {
        encoder.setComputePipelineState(pipeline)
        encoder.setBytes(&parameters, length: MemoryLayout<Parameters>.stride, index: 1)
        palette.withUnsafeBytes { bytes in
            if let address = bytes.baseAddress, !bytes.isEmpty {
                encoder.setBytes(address, length: bytes.count, index: 2)
            }
        }
        let threadWidth = pipeline.threadExecutionWidth
        let threadHeight = min(8, pipeline.maxTotalThreadsPerThreadgroup / threadWidth)
        encoder.dispatchThreadgroups(
            MTLSize(width: (size.width + threadWidth - 1) / threadWidth,
                    height: (size.height + threadHeight - 1) / threadHeight, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threadWidth, height: threadHeight, depth: 1)
        )
        encoder.endEncoding()
    }

    func writePNG(_ wallpaper: Wallpaper, size: PixelSize, to url: URL, time: Float = 0) async throws {
        let image = try await render(wallpaper, size: size, aspect: size.aspect, time: time)
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.pngFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.pngFailed }
        try (png as Data).write(to: url, options: .atomic)
    }
}
