import CoreGraphics
import LauncherTheme
import SwiftUI
#if canImport(PhotosUI)
import PhotosUI
#endif

/// What the cropped photo is for.
enum CoverCropTarget: Equatable {
    case cover(gameID: String)
    case appIcon

    var shape: CoverCropShape {
        switch self {
        case .cover: .cover
        case .appIcon: .icon
        }
    }
}

/// The frame a photo is cropped to, and the file that comes out.
public enum CoverCropShape: Sendable {
    /// 16:9, a JPEG.
    case cover
    /// Square, the PNG an app icon needs.
    case icon

    var aspectRatio: CGFloat { self == .cover ? CoverCropViewport.aspectRatio : 1 }
    /// Before the first layout.
    var standardSize: CGSize { self == .cover ? CGSize(width: 320, height: 180) : CGSize(width: 320, height: 320) }
    var title: String { self == .cover ? ShellStrings.text("Adjust Cover") : ShellStrings.text("Adjust icon") }
    var hint: String {
        self == .cover ? ShellStrings.text("Drag and pinch to fit 16:9. Double-tap to reset.")
                       : ShellStrings.text("Drag and pinch to fit the square. Double-tap to reset.")
    }

    func render(_ image: CGImage, viewport: CoverCropViewport, viewportSize: CGSize) -> Data? {
        switch self {
        case .cover: return CoverImageProcessor.renderCroppedJPEG(from: image, viewport: viewport, viewportSize: viewportSize)
        case .icon:
            let frame = viewport.cropRect(imageSize: CGSize(width: image.width, height: image.height), viewportSize: viewportSize)
            return image.cropping(to: frame.integral).flatMap { try? ThemePicture.png($0) }
        }
    }
}

/// Active state for an interactive crop session.
struct CoverCropSession: Identifiable {
    let id = UUID()
    let target: CoverCropTarget
    let gameTitle: String
    let image: CGImage
}

/// Interactive full-screen photo cropper supporting drag, pinch zoom, double-tap reset and re-picking.
public struct CoverCropView: View {
    public let shape: CoverCropShape
    public let gameTitle: String
    public let initialImage: CGImage
    public let allowsPhotoRepick: Bool
    public let onConfirm: (Data) -> Void
    public let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.shellIgnoresPress) private var ignoresPress
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    @State private var image: CGImage
    @State private var gesture = CoverCropGestureSession()
    @GestureState private var dragGestureActive = false
    @GestureState private var pinchGestureActive = false
    @State private var lastCropSize: CGSize = .zero
    @State private var exporting = false
    @State private var loadError = false
    @State private var decodeGeneration: UInt64 = 0
    #if canImport(PhotosUI)
    @State private var repickPresented = false
    @State private var repickItem: PhotosPickerItem?
    #endif

    private let frameCornerRadius: CGFloat = 14

    public init(
        shape: CoverCropShape = .cover,
        gameTitle: String,
        image: CGImage,
        allowsPhotoRepick: Bool = true,
        onConfirm: @escaping (Data) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.shape = shape
        self.gameTitle = gameTitle
        self.initialImage = image
        self.allowsPhotoRepick = allowsPhotoRepick
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _image = State(initialValue: image)
    }

    private var imageSize: CGSize {
        CGSize(width: max(1, image.width), height: max(1, image.height))
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                cropCanvas
                bottomBar
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        #if canImport(PhotosUI)
        .photosPicker(isPresented: $repickPresented, selection: $repickItem, matching: .images, photoLibrary: .shared())
        .onChange(of: repickItem) { _, item in
            guard let item else { return }
            repickItem = nil
            loadReplacement(item)
        }
        #endif
        .accessibilityIdentifier("coverCrop.view")
    }

    private var compactHeight: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    private var topBar: some View {
        VStack(spacing: compactHeight ? 2 : 4) {
            Text(shape.title)
                .shellText(compactHeight ? 15.5 : 17, .semibold, relativeTo: .headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("coverCrop.title")
            if !gameTitle.isEmpty {
                Text(gameTitle)
                    .shellText(13, .medium, relativeTo: .footnote)
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(loadError
                 ? ShellStrings.text("This image could not be opened. Choose a different photo.")
                 : shape.hint)
                .shellText(compactHeight ? 12 : 12.5, .regular, relativeTo: .footnote)
                .foregroundStyle(loadError ? ShellPalette.attention : .white.opacity(0.65))
                .lineLimit(compactHeight ? 1 : 2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .padding(.top, compactHeight ? 0 : 2)
        }
        .padding(.horizontal, 20)
        .padding(.top, compactHeight ? 6 : 14)
        .padding(.bottom, compactHeight ? 4 : 10)
    }

    private var cropCanvas: some View {
        GeometryReader { geometry in
            let canvasSize = geometry.size
            let cropSize = Self.cropFrameSize(in: canvasSize, shape: shape)
            let active = liveViewport(for: cropSize)
            let displayW = imageSize.width * active.scale
            let displayH = imageSize.height * active.scale

            ZStack {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: displayW, height: displayH)
                    .offset(active.offset)
                    .allowsHitTesting(false)

                CropMaskOverlay(
                    cropSize: cropSize,
                    cornerRadius: frameCornerRadius
                )
                .allowsHitTesting(false)
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($dragGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        guard !exporting else { return }
                        gesture.updateDrag(value.translation)
                    }
                    .onEnded { value in
                        guard !exporting else { return }
                        var updated = gesture
                        updated.endDrag(value.translation, imageSize: imageSize, viewportSize: cropSize)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88)) {
                            gesture = updated
                        }
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinchGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        guard !exporting else { return }
                        gesture.updatePinch(value.magnification)
                    }
                    .onEnded { value in
                        guard !exporting else { return }
                        var updated = gesture
                        updated.endPinch(value.magnification, imageSize: imageSize, viewportSize: cropSize)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88)) {
                            gesture = updated
                        }
                    }
            )
            .onChange(of: dragGestureActive) { wasActive, isActive in
                guard wasActive, !isActive else { return }
                Task { @MainActor in
                    guard gesture.isDragActive else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88)) {
                        gesture.cancelDrag()
                    }
                }
            }
            .onChange(of: pinchGestureActive) { wasActive, isActive in
                guard wasActive, !isActive else { return }
                Task { @MainActor in
                    guard gesture.isPinchActive else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88)) {
                        gesture.cancelPinch()
                    }
                }
            }
            .onTapGesture(count: 2) {
                guard !exporting else { return }
                let initial = CoverCropViewport.initial(imageSize: imageSize, viewportSize: cropSize)
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                    gesture.reset(to: initial)
                }
            }
            .onAppear {
                syncCropSize(cropSize)
            }
            .onChange(of: cropSize) { _, newSize in
                syncCropSize(newSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomBar: some View {
        HStack(spacing: compactHeight ? 8 : 12) {
            Button {
                if !ignoresPress() { onCancel() }
            } label: {
                Text(ShellStrings.text("Cancel"))
                    .shellType(ShellType.button)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, compactHeight ? 14 : 16)
                    .frame(minHeight: 44)
                    .background(.white.opacity(0.10), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .disabled(exporting)
            .accessibilityIdentifier("coverCrop.cancel")
            .shellTarget("crp.cancel", enabled: !exporting, radius: ShellFocusTarget.capsule) { onCancel() }

            Spacer(minLength: compactHeight ? 6 : 8)

            #if canImport(PhotosUI)
            if allowsPhotoRepick {
                Button {
                    if !ignoresPress() { repickPresented = true }
                } label: {
                    Label(ShellStrings.text("Choose Photo…"), systemImage: "photo.on.rectangle")
                        .shellType(ShellType.button)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, compactHeight ? 14 : 16)
                        .frame(minHeight: 44)
                        .background(.white.opacity(0.10), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .disabled(exporting)
                .accessibilityIdentifier("coverCrop.repick")
                .shellTarget("crp.repick", enabled: !exporting, radius: ShellFocusTarget.capsule) { repickPresented = true }

                Spacer(minLength: compactHeight ? 6 : 8)
            }
            #endif

            Button {
                if !ignoresPress() { confirmCrop() }
            } label: {
                HStack(spacing: 8) {
                    if exporting {
                        ProgressView()
                            .tint(ShellPalette.onFill)
                            .scaleEffect(0.85)
                    }
                    Text(ShellStrings.text("Done"))
                        .shellType(ShellType.button)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(ShellPalette.onFill)
                .padding(.horizontal, compactHeight ? 18 : 22)
                .frame(minHeight: 44)
                .background(ShellPalette.fill, in: Capsule())
                .opacity(exporting ? 0.7 : 1)
            }
            .buttonStyle(.plain)
            .disabled(exporting)
            .accessibilityIdentifier("coverCrop.done")
            .shellTarget("crp.done", enabled: !exporting, radius: ShellFocusTarget.capsule) { confirmCrop() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, compactHeight ? 8 : 16)
        .background(
            LinearGradient(
                colors: [.black.opacity(0), .black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    static func cropFrameSize(in canvasSize: CGSize, shape: CoverCropShape = .cover) -> CGSize {
        let maxW = max(120, canvasSize.width - 40)
        let maxH = max(68, canvasSize.height - 32)
        let width = min(maxW, maxH * shape.aspectRatio)
        return CGSize(width: width, height: width / shape.aspectRatio)
    }

    private func liveViewport(for cropSize: CGSize) -> CoverCropViewport {
        gesture.liveViewport(imageSize: imageSize, viewportSize: cropSize)
    }

    private func syncCropSize(_ newSize: CGSize) {
        guard newSize.width > 0, newSize.height > 0 else { return }
        if lastCropSize == .zero {
            gesture.reset(to: CoverCropViewport.initial(imageSize: imageSize, viewportSize: newSize))
        } else if lastCropSize != newSize {
            gesture.reset(to: gesture.viewport.adapted(from: lastCropSize, to: newSize, imageSize: imageSize))
        }
        lastCropSize = newSize
    }

    private func confirmCrop() {
        guard !exporting else { return }
        let cropSize = lastCropSize.width > 0 ? lastCropSize : shape.standardSize
        let finalViewport = liveViewport(for: cropSize)
        let sourceImage = image, shape = shape
        exporting = true
        Task {
            let file = await Task.detached(priority: .userInitiated) {
                shape.render(sourceImage, viewport: finalViewport, viewportSize: cropSize)
            }.value
            exporting = false
            if let file {
                onConfirm(file)
            } else {
                loadError = true
            }
        }
    }

    #if canImport(PhotosUI)
    private func loadReplacement(_ item: PhotosPickerItem) {
        decodeGeneration &+= 1
        let generation = decodeGeneration
        loadError = false
        Task {
            let rawData = try? await item.loadTransferable(type: Data.self)
            let decoded: CGImage?
            if let rawData {
                decoded = await Task.detached(priority: .userInitiated) {
                    CoverImageProcessor.decodeNormalizedImage(from: rawData)
                }.value
            } else {
                decoded = nil
            }
            guard decodeGeneration == generation else { return }
            guard let decoded else {
                loadError = true
                return
            }
            image = decoded
            let size = lastCropSize.width > 0 ? lastCropSize : shape.standardSize
            gesture.reset(to: CoverCropViewport.initial(
                imageSize: CGSize(width: decoded.width, height: decoded.height),
                viewportSize: size
            ))
        }
    }
    #endif
}

/// Even-odd dimmed mask with a crisp rounded cutout, white border, and subtle rule-of-thirds grid.
private struct CropMaskOverlay: View {
    let cropSize: CGSize
    let cornerRadius: CGFloat

    var body: some View {
        GeometryReader { geometry in
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let frame = CGRect(
                x: (bounds.width - cropSize.width) * 0.5,
                y: (bounds.height - cropSize.height) * 0.5,
                width: cropSize.width,
                height: cropSize.height
            )
            ZStack {
                Path { path in
                    path.addRect(bounds)
                    path.addRoundedRect(
                        in: frame,
                        cornerSize: CGSize(width: cornerRadius, height: cornerRadius)
                    )
                }
                .fill(Color.black.opacity(0.64), style: FillStyle(eoFill: true))

                // Rule-of-thirds guide lines inside the frame.
                Path { path in
                    for fraction in [CGFloat(1.0 / 3.0), CGFloat(2.0 / 3.0)] {
                        let x = frame.width * fraction
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: frame.height))

                        let y = frame.height * fraction
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: frame.width, y: y))
                    }
                }
                .stroke(Color.white.opacity(0.28), lineWidth: 0.75)
                .frame(width: frame.width, height: frame.height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .position(x: frame.midX, y: frame.midY)

                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.88), lineWidth: 1.5)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            }
        }
    }
}

private struct ShellAskChangeCoverKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: ((GameTile) -> Void)? = nil
}

extension EnvironmentValues {
    var shellAskChangeCover: ((GameTile) -> Void)? {
        get { self[ShellAskChangeCoverKey.self] }
        set { self[ShellAskChangeCoverKey.self] = newValue }
    }
}
