// Minimal Linux stand-in for the SwiftUI surface used by Glidepath's macOS sources.
// Verification only (scripts/check_linux.sh); never shipped. This is NOT SwiftUI: it is a type-level
// model (View/ViewBuilder/modifiers/property wrappers) that lets swiftc type-check our UI code on Linux.
@_exported import Foundation
@_exported import AppKit
@_exported import Combine

// MARK: - Core protocols

@MainActor
public protocol View {
    associatedtype Body: View
    @ViewBuilder @MainActor var body: Self.Body { get }
}

extension Never: View {
    public var body: Never { fatalError() }
}

/// Marker for stub primitive/container views whose real rendering is irrelevant for type-checking.
@MainActor
public protocol _StubView: View {}
public extension _StubView {
    var body: Never { fatalError() }
}

@MainActor
@resultBuilder
public enum ViewBuilder {
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildBlock<Content: View>(_ content: Content) -> Content { content }
    public static func buildBlock<C0: View, C1: View>(_ c0: C0, _ c1: C1) -> TupleView<(C0, C1)> { TupleView((c0, c1)) }
    public static func buildBlock<C0: View, C1: View, C2: View>(_ c0: C0, _ c1: C1, _ c2: C2) -> TupleView<(C0, C1, C2)> { TupleView((c0, c1, c2)) }
    public static func buildBlock<C0: View, C1: View, C2: View, C3: View>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3) -> TupleView<(C0, C1, C2, C3)> { TupleView((c0, c1, c2, c3)) }
    public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4) -> TupleView<(C0, C1, C2, C3, C4)> { TupleView((c0, c1, c2, c3, c4)) }
    public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5) -> TupleView<(C0, C1, C2, C3, C4, C5)> { TupleView((c0, c1, c2, c3, c4, c5)) }
    public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View, C6: View>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6) -> TupleView<(C0, C1, C2, C3, C4, C5, C6)> { TupleView((c0, c1, c2, c3, c4, c5, c6)) }
    public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View, C6: View, C7: View>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7) -> TupleView<(C0, C1, C2, C3, C4, C5, C6, C7)> { TupleView((c0, c1, c2, c3, c4, c5, c6, c7)) }
    public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View, C6: View, C7: View, C8: View>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8) -> TupleView<(C0, C1, C2, C3, C4, C5, C6, C7, C8)> { TupleView((c0, c1, c2, c3, c4, c5, c6, c7, c8)) }
    public static func buildBlock<C0: View, C1: View, C2: View, C3: View, C4: View, C5: View, C6: View, C7: View, C8: View, C9: View>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8, _ c9: C9) -> TupleView<(C0, C1, C2, C3, C4, C5, C6, C7, C8, C9)> { TupleView((c0, c1, c2, c3, c4, c5, c6, c7, c8, c9)) }
    public static func buildIf<Content: View>(_ content: Content?) -> Content? { content }
    public static func buildOptional<Content: View>(_ component: Content?) -> Content? { component }
    public static func buildEither<TrueContent: View, FalseContent: View>(first component: TrueContent) -> _ConditionalContent<TrueContent, FalseContent> { _ConditionalContent() }
    public static func buildEither<TrueContent: View, FalseContent: View>(second component: FalseContent) -> _ConditionalContent<TrueContent, FalseContent> { _ConditionalContent() }
    public static func buildLimitedAvailability<Content: View>(_ component: Content) -> Content { component }
}

extension Optional: View where Wrapped: View {
    public var body: Never { fatalError() }
}

public struct EmptyView: _StubView {
    public init() {}
}

public struct TupleView<T>: _StubView {
    public let value: T
    public init(_ value: T) { self.value = value }
}

public struct _ConditionalContent<TrueContent: View, FalseContent: View>: _StubView {
    public init() {}
}

// MARK: - Geometry / style primitives

public struct Alignment: Equatable {
    public init() {}
    public static let center = Alignment()
    public static let leading = Alignment()
    public static let trailing = Alignment()
    public static let top = Alignment()
    public static let bottom = Alignment()
    public static let topLeading = Alignment()
    public static let topTrailing = Alignment()
    public static let bottomLeading = Alignment()
    public static let bottomTrailing = Alignment()
    public static let firstTextBaseline = Alignment()
    public static let lastTextBaseline = Alignment()
}

public struct UnitPoint: Equatable {
    public init() {}
    public static let zero = UnitPoint()
    public static let center = UnitPoint()
    public static let top = UnitPoint()
    public static let bottom = UnitPoint()
    public static let leading = UnitPoint()
    public static let trailing = UnitPoint()
    public static let topLeading = UnitPoint()
    public static let topTrailing = UnitPoint()
    public static let bottomLeading = UnitPoint()
    public static let bottomTrailing = UnitPoint()
}

public enum Edge: Hashable {
    case top, bottom, leading, trailing
}

public extension Edge {
    struct Set: OptionSet {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let top = Set(rawValue: 1 << 0)
        public static let bottom = Set(rawValue: 1 << 1)
        public static let leading = Set(rawValue: 1 << 2)
        public static let trailing = Set(rawValue: 1 << 3)
        public static let horizontal: Set = [.leading, .trailing]
        public static let vertical: Set = [.top, .bottom]
        public static let all: Set = [.top, .bottom, .leading, .trailing]
    }
}

public struct Angle: Equatable {
    public var degrees: Double
    public init(degrees: Double) { self.degrees = degrees }
    public static func degrees(_ degrees: Double) -> Angle { Angle(degrees: degrees) }
    public static func radians(_ radians: Double) -> Angle { Angle(degrees: radians * 180 / .pi) }
}

public struct FillStyle: Equatable {
    public init() {}
}

public enum RoundedCornerStyle {
    case circular, continuous
}

public enum ColorScheme {
    case light, dark
}

public enum Visibility {
    case automatic, visible, hidden
}

public enum ControlSize {
    case mini, small, regular, large, extraLarge
}

public enum Axis {
    case horizontal, vertical
}

public enum TextSelection {
    case enabled, disabled
}

public enum ButtonRole {
    case destructive, cancel
}

public struct SubmitTriggers: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let text = SubmitTriggers(rawValue: 1 << 0)
    public static let search = SubmitTriggers(rawValue: 1 << 1)
}

public struct EnvironmentValues {
    public var colorScheme: ColorScheme = .light
    public init() {}
}

// MARK: - Shape styles & colors

public protocol ShapeStyle {}

public extension ShapeStyle where Self == Color {
    static var primary: Color { Color.primary }
    static var secondary: Color { Color.secondary }
    static var tertiary: Color { Color.tertiary }
    static var quaternary: Color { Color.quaternary }
    static var white: Color { Color.white }
    static var black: Color { Color.black }
    static var clear: Color { Color.clear }
}

public struct Color: ShapeStyle, _StubView {
    nonisolated public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {}
    nonisolated public init(nsColor: NSColor) {}
    nonisolated public func opacity(_ opacity: Double) -> Color { Color(red: 0, green: 0, blue: 0) }
    nonisolated public static let black = Color(red: 0, green: 0, blue: 0)
    nonisolated public static let white = Color(red: 1, green: 1, blue: 1)
    nonisolated public static let clear = Color(red: 0, green: 0, blue: 0, opacity: 0)
    nonisolated public static let primary = Color(red: 1, green: 1, blue: 1)
    nonisolated public static let secondary = Color(red: 0.7, green: 0.7, blue: 0.7)
    nonisolated public static let tertiary = Color(red: 0.5, green: 0.5, blue: 0.5)
    nonisolated public static let quaternary = Color(red: 0.4, green: 0.4, blue: 0.4)
    nonisolated public static let gray = Color(red: 0.5, green: 0.5, blue: 0.5)
    nonisolated public static let red = Color(red: 1, green: 0, blue: 0)
    nonisolated public static let orange = Color(red: 1, green: 0.5, blue: 0)
    nonisolated public static let yellow = Color(red: 1, green: 0.9, blue: 0)
    nonisolated public static let green = Color(red: 0, green: 0.8, blue: 0)
    nonisolated public static let blue = Color(red: 0, green: 0.5, blue: 1)
    nonisolated public static let accentColor = Color(red: 0, green: 0.5, blue: 1)
}

public struct LinearGradient: ShapeStyle, _StubView {
    nonisolated public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {}
    nonisolated public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {}
}

public enum Gradient {
    public struct Stop: Equatable {
        public init(color: Color, location: CGFloat) {}
    }
}

public struct AnyShapeStyle: ShapeStyle {
    public init<S: ShapeStyle>(_ style: S) {}
}

// MARK: - Shapes

@MainActor
public protocol Shape: _StubView {}

@MainActor
public protocol InsettableShape: Shape {}

public struct RoundedRectangle: InsettableShape {
    public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .circular) {}
}

public struct Capsule: InsettableShape {
    public init() {}
}

public struct Circle: InsettableShape {
    public init() {}
}

public struct Rectangle: InsettableShape {
    public init() {}
}

public extension Shape {
    func fill<S: ShapeStyle>(_ content: S, style: FillStyle = FillStyle()) -> _ModifiedView<Self> { _ModifiedView(self) }
    func stroke<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1) -> _ModifiedView<Self> { _ModifiedView(self) }
}

public extension InsettableShape {
    func strokeBorder<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1) -> _ModifiedView<Self> { _ModifiedView(self) }
}

// MARK: - Fonts & animation

public struct Font: Equatable {
    public struct Weight: Equatable {
        public let rawValue: CGFloat
        public init(rawValue: CGFloat) { self.rawValue = rawValue }
        public static let ultraLight = Weight(rawValue: -0.8)
        public static let thin = Weight(rawValue: -0.6)
        public static let light = Weight(rawValue: -0.4)
        public static let regular = Weight(rawValue: 0)
        public static let medium = Weight(rawValue: 0.23)
        public static let semibold = Weight(rawValue: 0.3)
        public static let bold = Weight(rawValue: 0.4)
        public static let heavy = Weight(rawValue: 0.56)
        public static let black = Weight(rawValue: 0.62)
    }
    public enum Design {
        case `default`, serif, rounded, monospaced
    }
    public static func system(size: CGFloat, weight: Weight = .regular, design: Design = .default) -> Font {
        Font()
    }
}

public struct Animation: Equatable {
    public static let `default` = Animation()
    public static func easeOut(duration: Double) -> Animation { Animation() }
    public static func easeIn(duration: Double) -> Animation { Animation() }
    public static func easeInOut(duration: Double) -> Animation { Animation() }
    public static func linear(duration: Double) -> Animation { Animation() }
    public static func spring(duration: Double = 0.5) -> Animation { Animation() }
}

public func withAnimation<Result>(_ animation: Animation = .default, _ body: () throws -> Result) rethrows -> Result {
    try body()
}

// MARK: - Property wrappers

@propertyWrapper
public struct State<Value> {
    public init(wrappedValue value: Value) {}
    public init(initialValue value: Value) {}
    public var wrappedValue: Value {
        get { fatalError("stub") }
        nonmutating set {}
    }
    public var projectedValue: Binding<Value> {
        Binding(get: { fatalError("stub") }, set: { _ in })
    }
}

@propertyWrapper
public struct Binding<Value> {
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {}
    public var wrappedValue: Value {
        get { fatalError("stub") }
        nonmutating set {}
    }
    public var projectedValue: Binding<Value> { self }
}

@propertyWrapper
public struct ObservedObject<ObjectType: ObservableObject> {
    private let object: ObjectType
    public init(wrappedValue: ObjectType) { self.object = wrappedValue }
    public init(initialValue: ObjectType) { self.object = initialValue }
    public var wrappedValue: ObjectType { object }
    public var projectedValue: Wrapper { Wrapper() }
    @dynamicMemberLookup
    public struct Wrapper {
        public subscript<Subject>(dynamicMember keyPath: ReferenceWritableKeyPath<ObjectType, Subject>) -> Binding<Subject> {
            Binding(get: { fatalError("stub") }, set: { _ in })
        }
    }
}

@propertyWrapper
public struct FocusState<Value: Hashable> {
    public init() {}
    public var wrappedValue: Value {
        get { fatalError("stub") }
        nonmutating set {}
    }
    public var projectedValue: FocusState<Value>.Binding { Binding() }
    public struct Binding {
        public init() {}
    }
}

// MARK: - Preference keys

public protocol PreferenceKey {
    associatedtype Value
    static var defaultValue: Value { get }
    static func reduce(value: inout Value, nextValue: () -> Value)
}

// MARK: - Text & images

public struct Text: _StubView {
    public enum TruncationMode {
        case head, tail, middle
    }
    public init<S: StringProtocol>(_ content: S) {}
    public init(verbatim content: String) {}
}

public struct Image: _StubView {
    public init(systemName: String) {}
    public init(_ name: String, bundle: Bundle? = nil) {}
}

public struct Label: _StubView {
    public init(_ title: String, systemImage: String) {}
}

public struct Spacer: _StubView {
    public init(minLength: CGFloat? = nil) {}
}

public struct Divider: _StubView {
    public init() {}
}

public struct ProgressView: _StubView {
    public init() {}
}

public struct GeometryProxy {
    public var size: CGSize { .zero }
}

public struct GeometryReader<Content: View>: _StubView {
    public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) {}
}

// MARK: - Stacks & containers

public struct VStack<Content: View>: _StubView {
    public init(alignment: Alignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {}
}

public struct HStack<Content: View>: _StubView {
    public init(alignment: Alignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {}
}

public struct ZStack<Content: View>: _StubView {
    public init(alignment: Alignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {}
}

public struct LazyVStack<Content: View>: _StubView {
    public init(alignment: Alignment = .center, spacing: CGFloat? = nil, pinnedViews: Int = 0, @ViewBuilder content: () -> Content) {}
}

public struct Group<Content: View>: _StubView {
    public init(@ViewBuilder content: () -> Content) {}
}

public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content: View>: _StubView {
    public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) where Data.Element: Identifiable, ID == Data.Element.ID {
        _ = content
    }
    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) {
        _ = (id, content)
    }
}

public struct ScrollView<Content: View>: _StubView {
    public init(_ axes: Axis = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Content) {}
}

public struct ScrollViewProxy {
    public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {}
}

public struct ScrollViewReader<Content: View>: _StubView {
    public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) {}
}

// MARK: - Controls

public struct Button<Label: View>: _StubView {
    public init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {}
}

public extension Button where Label == Text {
    init<S: StringProtocol>(_ title: S, action: @escaping () -> Void) {
        self.init(action: action, label: { Text(String(title)) })
    }
    init<S: StringProtocol>(_ title: S, role: ButtonRole?, action: @escaping () -> Void) {
        self.init(action: action, label: { Text(String(title)) })
    }
}

public struct ButtonStyleConfiguration {
    public struct Label: _StubView {
        public init() {}
    }
    public var label: Label { fatalError("stub") }
    public var isPressed: Bool { false }
}

@MainActor
public protocol ButtonStyle {
    associatedtype Body: View
    typealias Configuration = ButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Self.Configuration) -> Self.Body
}

public protocol PrimitiveButtonStyle {}
public struct _PlainButtonStyle: PrimitiveButtonStyle {}
public struct _BorderedButtonStyle: PrimitiveButtonStyle {}
public struct _BorderedProminentButtonStyle: PrimitiveButtonStyle {}
public extension PrimitiveButtonStyle where Self == _PlainButtonStyle {
    static var plain: _PlainButtonStyle { _PlainButtonStyle() }
}
public extension PrimitiveButtonStyle where Self == _BorderedButtonStyle {
    static var bordered: _BorderedButtonStyle { _BorderedButtonStyle() }
}
public extension PrimitiveButtonStyle where Self == _BorderedProminentButtonStyle {
    static var borderedProminent: _BorderedProminentButtonStyle { _BorderedProminentButtonStyle() }
}

public struct KeyboardShortcut {
    public static let defaultAction = KeyboardShortcut()
    public static let cancelAction = KeyboardShortcut()
    public init() {}
}

public struct TextField: _StubView {
    public init<S: StringProtocol>(_ title: S, text: Binding<String>) {}
}

public struct SecureField: _StubView {
    public init<S: StringProtocol>(_ title: S, text: Binding<String>) {}
}

public struct TextEditor: _StubView {
    public init(text: Binding<String>) {}
}

public struct Picker<Label: View, SelectionValue: Hashable, Content: View>: _StubView {
    public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {}
}

public extension Picker where Label == Text {
    init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content, label: { Text(String(title)) })
    }
}

public protocol PickerStyle {}
public struct _MenuPickerStyle: PickerStyle {}
public struct _SegmentedPickerStyle: PickerStyle {}
public extension PickerStyle where Self == _MenuPickerStyle {
    static var menu: _MenuPickerStyle { _MenuPickerStyle() }
}
public extension PickerStyle where Self == _SegmentedPickerStyle {
    static var segmented: _SegmentedPickerStyle { _SegmentedPickerStyle() }
}

public struct Toggle<Label: View>: _StubView {
    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {}
}

public extension Toggle where Label == Text {
    init(_ title: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn, label: { Text(title) })
    }
}

public protocol ToggleStyle {}
public struct _SwitchToggleStyle: ToggleStyle {}
public struct _CheckboxToggleStyle: ToggleStyle {}
public extension ToggleStyle where Self == _SwitchToggleStyle {
    static var `switch`: _SwitchToggleStyle { _SwitchToggleStyle() }
}
public extension ToggleStyle where Self == _CheckboxToggleStyle {
    static var checkbox: _CheckboxToggleStyle { _CheckboxToggleStyle() }
}

public struct Stepper<Label: View>: _StubView {
    public init<V>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Label) where V: Strideable, V.Stride: SignedNumeric {
        _ = (value, bounds, step, label)
    }
}

public struct Slider: _StubView {
    public init<V>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1) where V: Strideable, V.Stride: SignedNumeric {
        _ = (value, bounds, step)
    }
}

public struct Menu<Content: View, Label: View>: _StubView {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {}
}

public protocol MenuStyle {}
public struct _BorderlessButtonMenuStyle: MenuStyle {}
public extension MenuStyle where Self == _BorderlessButtonMenuStyle {
    static var borderlessButton: _BorderlessButtonMenuStyle { _BorderlessButtonMenuStyle() }
}

public protocol TextFieldStyle {}
public struct _PlainTextFieldStyle: TextFieldStyle {}
public struct _RoundedBorderTextFieldStyle: TextFieldStyle {}
public extension TextFieldStyle where Self == _PlainTextFieldStyle {
    static var plain: _PlainTextFieldStyle { _PlainTextFieldStyle() }
}
public extension TextFieldStyle where Self == _RoundedBorderTextFieldStyle {
    static var roundedBorder: _RoundedBorderTextFieldStyle { _RoundedBorderTextFieldStyle() }
}

// MARK: - NSView bridging

@MainActor
public protocol NSViewRepresentable: View {
    associatedtype NSViewType: NSView
    typealias Context = NSViewRepresentableContext<Self>
    func makeNSView(context: Context) -> NSViewType
    func updateNSView(_ nsView: NSViewType, context: Context)
}

public extension NSViewRepresentable {
    var body: Never { fatalError() }
}

public struct NSViewRepresentableContext<Representable> {
    public init() {}
}

@MainActor
public final class NSHostingView<Content: View>: NSView {
    public init(rootView: Content) {
        super.init(frame: .zero)
    }
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
}

// MARK: - Modifiers

public struct _ModifiedView<Content: View>: _StubView {
    public let content: Content
    public init(_ content: Content) { self.content = content }
}

public extension View {
    func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> _ModifiedView<Self> { _ModifiedView(self) }
    func frame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> _ModifiedView<Self> { _ModifiedView(self) }
    func padding(_ length: CGFloat) -> _ModifiedView<Self> { _ModifiedView(self) }
    func padding(_ edges: Edge.Set, _ length: CGFloat? = nil) -> _ModifiedView<Self> { _ModifiedView(self) }
    func fixedSize() -> _ModifiedView<Self> { _ModifiedView(self) }
    func fixedSize(horizontal: Bool, vertical: Bool) -> _ModifiedView<Self> { _ModifiedView(self) }
    func background<Background: View>(_ background: Background, alignment: Alignment = .center) -> _ModifiedView<Self> { _ModifiedView(self) }
    func overlay<Overlay: View>(_ overlay: Overlay, alignment: Alignment = .center) -> _ModifiedView<Self> { _ModifiedView(self) }
    func clipShape<S: Shape>(_ shape: S, style: FillStyle = FillStyle()) -> _ModifiedView<Self> { _ModifiedView(self) }
    func contentShape<S: Shape>(_ shape: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func shadow(color: Color, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> _ModifiedView<Self> { _ModifiedView(self) }
    func opacity(_ opacity: Double) -> _ModifiedView<Self> { _ModifiedView(self) }
    func scaleEffect(_ scale: CGFloat, anchor: UnitPoint = .center) -> _ModifiedView<Self> { _ModifiedView(self) }
    func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> _ModifiedView<Self> { _ModifiedView(self) }
    func font(_ font: Font?) -> _ModifiedView<Self> { _ModifiedView(self) }
    func foregroundStyle<S: ShapeStyle>(_ style: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func tint<S: ShapeStyle>(_ tint: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func lineLimit(_ number: Int?) -> _ModifiedView<Self> { _ModifiedView(self) }
    func truncationMode(_ mode: Text.TruncationMode) -> _ModifiedView<Self> { _ModifiedView(self) }
    func lineSpacing(_ lineSpacing: CGFloat) -> _ModifiedView<Self> { _ModifiedView(self) }
    func tracking(_ tracking: CGFloat) -> _ModifiedView<Self> { _ModifiedView(self) }
    func textSelection(_ selection: TextSelection) -> _ModifiedView<Self> { _ModifiedView(self) }
    func labelsHidden() -> _ModifiedView<Self> { _ModifiedView(self) }
    func disabled(_ disabled: Bool) -> _ModifiedView<Self> { _ModifiedView(self) }
    func controlSize(_ size: ControlSize) -> _ModifiedView<Self> { _ModifiedView(self) }
    func buttonStyle<S: ButtonStyle>(_ style: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func buttonStyle<S: PrimitiveButtonStyle>(_ style: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func pickerStyle<S: PickerStyle>(_ style: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func toggleStyle<S: ToggleStyle>(_ style: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func textFieldStyle<S: TextFieldStyle>(_ style: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func menuStyle<S: MenuStyle>(_ style: S) -> _ModifiedView<Self> { _ModifiedView(self) }
    func keyboardShortcut(_ shortcut: KeyboardShortcut) -> _ModifiedView<Self> { _ModifiedView(self) }
    func help(_ text: String) -> _ModifiedView<Self> { _ModifiedView(self) }
    func allowsHitTesting(_ enabled: Bool) -> _ModifiedView<Self> { _ModifiedView(self) }
    func animation<V: Equatable>(_ animation: Animation, value: V) -> _ModifiedView<Self> { _ModifiedView(self) }
    func id<ID: Hashable>(_ id: ID) -> _ModifiedView<Self> { _ModifiedView(self) }
    func tag<V: Hashable>(_ tag: V) -> _ModifiedView<Self> { _ModifiedView(self) }
    func accessibilityLabel(_ label: String) -> _ModifiedView<Self> { _ModifiedView(self) }
    func scrollContentBackground(_ visibility: Visibility) -> _ModifiedView<Self> { _ModifiedView(self) }
    func preference<K: PreferenceKey>(key: K.Type, value: K.Value) -> _ModifiedView<Self> { _ModifiedView(self) }
    func onPreferenceChange<K: PreferenceKey>(_ key: K.Type, perform action: @escaping (K.Value) -> Void) -> _ModifiedView<Self> { _ModifiedView(self) }
    func onChange<V: Equatable>(of value: V, _ action: @escaping (V, V) -> Void) -> _ModifiedView<Self> { _ModifiedView(self) }
    func onReceive<P: Combine.Publisher>(_ publisher: P, perform action: @escaping (P.Output) -> Void) -> _ModifiedView<Self> { _ModifiedView(self) }
    func onAppear(perform action: (() -> Void)? = nil) -> _ModifiedView<Self> { _ModifiedView(self) }
    func onDisappear(perform action: (() -> Void)? = nil) -> _ModifiedView<Self> { _ModifiedView(self) }
    func onHover(perform action: @escaping (Bool) -> Void) -> _ModifiedView<Self> { _ModifiedView(self) }
    func onSubmit(of triggers: SubmitTriggers = .text, _ action: @escaping () -> Void) -> _ModifiedView<Self> { _ModifiedView(self) }
    func focused(_ binding: FocusState<Bool>.Binding) -> _ModifiedView<Self> { _ModifiedView(self) }
    func focused<Value: Hashable>(_ binding: FocusState<Value>.Binding, equals value: Value) -> _ModifiedView<Self> { _ModifiedView(self) }
    func popover<Content: View>(isPresented: Binding<Bool>, arrowEdge: Edge = .top, @ViewBuilder content: @escaping () -> Content) -> _ModifiedView<Self> { _ModifiedView(self) }
    func confirmationDialog<A: View, M: View>(_ title: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> _ModifiedView<Self> { _ModifiedView(self) }
    func environment<V>(_ keyPath: WritableKeyPath<EnvironmentValues, V>, _ value: V) -> _ModifiedView<Self> { _ModifiedView(self) }
    func preferredColorScheme(_ colorScheme: ColorScheme?) -> _ModifiedView<Self> { _ModifiedView(self) }
}
