// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import UIKit

/// A slideshow of the slides not skipped, full screen, as Keynote plays: a tap or a swipe to the
/// left goes on, a tap at the left edge or a swipe to the right goes back, after the last slide
/// it ends. Transitions are Core Animation's nearest to the slides' (fade, push, cover, uncover;
/// the others fade); slides that go on by themselves do. Animations of objects aren't played.
///
/// With an external display (`SlideshowSceneDelegate`, AirPlay or a cable) the slides show there
/// and the device shows the presenter view: the slide, the next one, the notes and the time; it
/// can be turned on without one too.
final class SlideshowViewController: UIViewController {

    private let document: EODocument
    private let slides: [SlideInfo]
    private let slideSize: CGSize
    /// The slides shown, without the skipped ones
    private let order: [Int]
    private var position: Int
    private let stage = SlideStageView()
    private let presenter = UIStackView()
    private let nextSlide = UIImageView()
    private let notes = UITextView()
    private let status = UILabel()
    private let closeButton = UIButton(type: .system)
    private let presenterButton = UIButton(type: .system)
    private let started = Date()
    private var clock: Timer?
    private var advance: DispatchWorkItem?
    /// Rendered slides at the size they were rendered for
    private var images: [Int: UIImage] = [:]
    private var imagesSize = CGSize.zero
    private var presenterOn = false
    /// After the slideshow ended
    var onEnd: (() -> Void)?

    private var external: SlideStageView? { SlideshowSceneDelegate.stage }

    init(document: EODocument, slides: [SlideInfo], start: Int, slideSize: CGSize) {
        self.document = document
        self.slides = slides
        self.slideSize = slideSize
        order = slides.indices.filter { !slides[$0].hidden }
        position = order.firstIndex { $0 >= start } ?? 0
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    /// Slides are wide: phones turn
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        traitCollection.userInterfaceIdiom == .phone && slideSize.width > slideSize.height ? .landscape : .all
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "slides.show"
        stage.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stage)

        nextSlide.contentMode = .scaleAspectFit
        nextSlide.backgroundColor = UIColor(white: 0.15, alpha: 1)
        nextSlide.accessibilityIdentifier = "slides.show.next"
        notes.backgroundColor = .clear
        notes.textColor = .white
        notes.font = .preferredFont(forTextStyle: .title3)
        notes.adjustsFontForContentSizeCategory = true
        notes.isEditable = false
        notes.accessibilityIdentifier = "slides.show.notes"
        status.textColor = .white
        status.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .headline).pointSize, weight: .semibold)
        status.accessibilityIdentifier = "slides.show.status"
        let nextLabel = UILabel()
        nextLabel.text = String(localized: "Next")
        nextLabel.textColor = .lightGray
        nextLabel.font = .preferredFont(forTextStyle: .caption1)
        presenter.axis = .vertical
        presenter.spacing = 8
        for subview in [status, nextLabel, nextSlide, notes] { presenter.addArrangedSubview(subview) }
        presenter.setCustomSpacing(16, after: status)
        presenter.setCustomSpacing(16, after: nextSlide)
        presenter.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(presenter)

        configure(closeButton, "xmark", String(localized: "End Slideshow"), "slides.show.close") { $0.dismiss(animated: true) }
        configure(presenterButton, "rectangle.split.2x1", String(localized: "Presenter View"), "slides.show.presenter") {
            $0.presenterOn.toggle()
            $0.layOut()
        }
        let buttons = UIStackView(arrangedSubviews: [closeButton, UIView(), presenterButton])
        buttons.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(buttons)
        NSLayoutConstraint.activate([
            buttons.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            buttons.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            buttons.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            nextSlide.heightAnchor.constraint(equalTo: nextSlide.widthAnchor, multiplier: slideSize.height / max(slideSize.width, 1))
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        view.addGestureRecognizer(tap)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(externalChanged), name: SlideshowSceneDelegate.changed, object: nil)
        layOut()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateStatus() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        clock?.invalidate()
        advance?.cancel()
        external?.show(nil, transition: nil)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { onEnd?() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The first layout, or a turn of the device: the slides at the new size
        if renderSize != imagesSize, renderSize.width > 0 {
            images = [:]
            show(animated: false)
        }
    }

    private var stageConstraints: [NSLayoutConstraint] = []

    /// Full screen, or the presenter view: the slide at the leading side, the time, the next slide and the notes beside it
    private func layOut() {
        let presenting = presenterOn || external != nil
        NSLayoutConstraint.deactivate(stageConstraints)
        let safe = view.safeAreaLayoutGuide
        stageConstraints = presenting ? [
            stage.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
            stage.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            stage.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
            stage.widthAnchor.constraint(equalTo: safe.widthAnchor, multiplier: 0.6, constant: -24),
            presenter.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
            presenter.leadingAnchor.constraint(equalTo: stage.trailingAnchor, constant: 16),
            presenter.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            presenter.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16)
        ] : [
            stage.topAnchor.constraint(equalTo: view.topAnchor), stage.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stage.leadingAnchor.constraint(equalTo: view.leadingAnchor), stage.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ]
        NSLayoutConstraint.activate(stageConstraints)
        presenter.isHidden = !presenting
        presenterButton.isHidden = external != nil
        presenterButton.isSelected = presenting
        view.layoutIfNeeded()
        updatePresenter()
    }

    @objc private func externalChanged() {
        layOut()
        images = [:]
        show(animated: false)
    }

    // MARK: - Slides

    /// The size slides are rendered at, in pixels: the external display's, else the device's stage
    private var renderSize: CGSize {
        if let external {
            let scale = external.window?.screen.scale ?? 1
            return CGSize(width: external.bounds.width * scale, height: external.bounds.height * scale)
        }
        let scale = traitCollection.displayScale
        return CGSize(width: stage.bounds.width * scale, height: stage.bounds.height * scale)
    }

    private func go(_ delta: Int) {
        let target = position + delta
        guard target >= 0 else { return }
        guard target < order.count else { return dismiss(animated: true) }
        position = target
        show(animated: delta > 0)
    }

    private func show(animated: Bool) {
        guard order.indices.contains(position) else { return }
        let slide = order[position]
        let transition = animated ? slides[slide].transition : nil
        advance?.cancel()
        image(slide) { [weak self] image in
            guard let self, order[position] == slide else { return }
            (external ?? stage).show(image, transition: transition)
            if external != nil { stage.show(image, transition: nil) }
            updatePresenter()
            if let info = slides[slide].transition, info.advanceAfter {
                let work = DispatchWorkItem { [weak self] in self?.go(1) }
                advance = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(info.durationMs + info.afterMs), execute: work)
            }
            // The next one, so that it shows at once
            if let next = order[safe: position + 1] { self.image(next) { _ in } }
        }
    }

    /// A slide at the render size, rendered on the engine's thread once
    private func image(_ slide: Int, then: @escaping (UIImage?) -> Void) {
        let size = renderSize
        if size == imagesSize, let image = images[slide] { return then(image) }
        if size != imagesSize {
            images = [:]
            imagesSize = size
        }
        let scale = slideSize.width / max(slideSize.height, 1) > size.width / max(size.height, 1)
            ? size.width / max(slideSize.width, 1) : size.height / max(slideSize.height, 1)
        let width = Int(slideSize.width * scale), height = Int(slideSize.height * scale)
        guard width > 0, height > 0 else { return then(nil) }
        EngineThread.shared.async { [document] in
            let image = render(document, page: slide, pageWidth: width, pageHeight: height, x: 0, y: 0, width: width, height: height, kind: "slideshow")
            DispatchQueue.main.async { [weak self] in
                let image = image.map { UIImage(cgImage: $0) }
                if let self, size == imagesSize { images[slide] = image }
                then(image)
            }
        }
    }

    private func updatePresenter() {
        updateStatus()
        guard !presenter.isHidden, order.indices.contains(position) else { return }
        let slide = order[position]
        let text = slides[slide].notes
        notes.text = text.isEmpty ? String(localized: "No presenter notes") : text
        notes.textColor = text.isEmpty ? .gray : .white
        if let next = order[safe: position + 1] {
            nextSlide.image = images[next]
            image(next) { [weak self] image in
                guard let self, order[safe: position + 1] == next else { return }
                nextSlide.image = image
            }
        } else {
            nextSlide.image = nil
        }
    }

    private func updateStatus() {
        let seconds = Int(Date().timeIntervalSince(started))
        let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
        status.text = String(localized: "\(position + 1) of \(order.count)  \(time)")
    }

    // MARK: - Touches

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        let x = recognizer.location(in: stage).x
        if x < stage.bounds.width / 4 { return go(-1) }
        // Slides that go on only after their time don't on a tap
        if let transition = slides[order[position]].transition, transition.advanceAfter, !transition.onClick { return }
        go(1)
    }

    @objc private func swiped(_ recognizer: UISwipeGestureRecognizer) {
        switch recognizer.direction {
        case .left: go(1)
        case .right: go(-1)
        default: dismiss(animated: true)
        }
    }

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand.inputRightArrow, UIKeyCommand.inputDownArrow, " ", UIKeyCommand.inputLeftArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputEscape]
            .map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(keyPressed)) }
    }

    @objc private func keyPressed(_ command: UIKeyCommand) {
        switch command.input {
        case UIKeyCommand.inputLeftArrow, UIKeyCommand.inputUpArrow: go(-1)
        case UIKeyCommand.inputEscape: dismiss(animated: true)
        default: go(1)
        }
    }

    private func configure(_ button: UIButton, _ symbol: String, _ title: String, _ identifier: String,
                           action: @escaping (SlideshowViewController) -> Void) {
        var configuration = UIButton.Configuration.gray()
        configuration.image = UIImage(systemName: symbol)
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = .white
        configuration.baseBackgroundColor = UIColor(white: 0.3, alpha: 0.6)
        button.configuration = configuration
        button.accessibilityLabel = title
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { [weak self] _ in self.map(action) }, for: .primaryActionTriggered)
    }
}

/// A slide on black, letterboxed, changing with a transition.
final class SlideStageView: UIView {

    private let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        imageView.contentMode = .scaleAspectFit
        imageView.frame = bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.accessibilityIdentifier = "slides.show.slide"
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ image: UIImage?, transition: SlideTransition?) {
        if let transition, transition.type != 0 {
            let animation = CATransition()
            animation.duration = Double(transition.durationMs > 0 ? transition.durationMs : 700) / 1000
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // Asc.c_oAscSlideTransitionTypes: 2 push, 5 uncover, 6 cover; c_oAscSlideTransitionParams
            // 2 to 5: the new slide comes from the left, top, right, bottom (UIKit's y goes down)
            animation.type = [2: .push, 5: .reveal, 6: .moveIn][transition.type] ?? .fade
            animation.subtype = [2: .fromLeft, 3: .fromBottom, 4: .fromRight, 5: .fromTop][transition.option] ?? .fromRight
            imageView.layer.add(animation, forKey: "transition")
        }
        imageView.image = image
    }
}

/// The scene of an external display (AirPlay or a cable): the slideshow's slides while one plays,
/// black otherwise. Give it to the external display's role in the app's scene configuration
/// (`UISceneConfiguration.delegateClass`, role `.windowExternalDisplayNonInteractive`).
public final class SlideshowSceneDelegate: UIResponder, UIWindowSceneDelegate {

    /// Posted when an external display comes or goes
    static let changed = Notification.Name("eu.eurooffice.editors.externalDisplay")
    /// The external display's slide, while one is connected
    @MainActor static private(set) weak var stage: SlideStageView?

    public var window: UIWindow?

    public func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        let stage = SlideStageView()
        controller.view = stage
        window.rootViewController = controller
        window.isHidden = false
        self.window = window
        Self.stage = stage
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    public func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        Self.stage = nil
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif
