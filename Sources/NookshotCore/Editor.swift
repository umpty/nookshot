package import CoreGraphics
package import Foundation

/// What a person does to a picture, as a value: marks, what is selected, the tool, and every earlier state.
package struct Editor: Sendable {
  package struct Modifiers: OptionSet, Sendable {
    package let rawValue: Int
    package init(rawValue: Int) { self.rawValue = rawValue }
    /// Straight lines and even areas, or one more mark in the selection.
    package static let shift = Modifiers(rawValue: 1)
    /// Selects whatever the tool is.
    package static let command = Modifiers(rawValue: 2)
  }

  package enum Answer: Sendable, Equatable {
    case done
    /// The empty part of the picture was taken with the selection tool.
    case pan
    case editText(UUID)
  }

  private enum Gesture: Sendable {
    case draw(anchor: CGPoint)
    case move(start: CGPoint, original: [UUID: Mark])
    case resize(Handle, original: Mark)
    case crop(Handle?, start: CGPoint, original: CGRect)
    case newCrop(anchor: CGPoint)
  }

  private static let clickInPoints: CGFloat = 3
  private static let copyInPoints: CGFloat = 12
  private static let smallestCrop: CGFloat = 8

  /// The size of the picture in pixels.
  package let size: CGSize
  package let scale: CGFloat
  package private(set) var drawing: Drawing
  package private(set) var selection: Set<UUID> = []
  package private(set) var tool: Tool
  package private(set) var styles: [Tool: Style]
  /// The crop while it is being chosen.
  package private(set) var pendingCrop: CGRect?

  private var past: [Drawing] = []
  private var future: [Drawing] = []
  private var gesture: Gesture?
  private var before: Drawing?
  private var travelled = false
  private var nudged: Set<UUID>?
  private var textBefore: Drawing?
  private var previousTool: Tool
  private var seeds = SystemRandomNumberGenerator()

  package init(size: CGSize, scale: CGFloat, drawing: Drawing, tool: Tool, styles: [Tool: Style]) {
    self.size = size
    self.scale = scale
    self.drawing = drawing
    self.tool = tool == .crop ? .select : tool
    self.styles = styles
    previousTool = self.tool
  }

  package var extent: CGRect { drawing.extent(of: size) }
  package var isDrawing: Bool { gesture != nil }
  package var canUndo: Bool { !past.isEmpty }
  package var canRedo: Bool { !future.isEmpty }

  package func mark(_ id: UUID) -> Mark? { drawing.marks.first { $0.id == id } }

  package var selectedMarks: [Mark] { drawing.marks.filter { selection.contains($0.id) } }

  /// The mark whose handles are shown.
  package var held: Mark? { selection.count == 1 ? selectedMarks.first : nil }

  /// The tool whose colour and thickness are shown and changed.
  package var styledTool: Tool { selectedMarks.first?.tool ?? tool }
  package var style: Style { selectedMarks.first?.style ?? styles[tool] ?? tool.style }

  // MARK: Tools

  package mutating func take(_ next: Tool) {
    guard next != tool else { return }
    if tool == .crop { applyCrop() }
    nudged = nil
    if next == .crop {
      previousTool = tool
      pendingCrop = extent
    }
    if next != .select { selection = [] }
    tool = next
  }

  package mutating func set(ink: Ink) { restyle { $0.ink = ink } }

  package mutating func set(thickness: Thickness) { restyle { $0.thickness = thickness } }

  private mutating func restyle(_ change: (inout Style) -> Void) {
    nudged = nil
    var remembered = style
    change(&remembered)
    if styledTool != .select, styledTool != .crop { styles[styledTool] = remembered }
    guard !selection.isEmpty else { return }
    let scale = scale
    let selection = selection
    commit { drawing in
      for index in drawing.marks.indices where selection.contains(drawing.marks[index].id) {
        let old = drawing.marks[index].style.thickness
        change(&drawing.marks[index].style)
        if drawing.marks[index].style.thickness != old {
          drawing.marks[index].fitThickness(scale: scale)
        }
      }
    }
  }

  // MARK: Mouse

  /// `reach` is how far next to a line still counts, in pixels of the picture.
  package mutating func press(at point: CGPoint, modifiers: Modifiers = [], reach: CGFloat)
    -> Answer
  {
    nudged = nil
    travelled = false
    before = drawing
    if tool == .crop {
      pressCrop(at: point, reach: reach)
      return .done
    }
    if let held,
      let handle = held.handles.first(where: {
        held.position(of: $0, scale: scale).distance(to: point) <= 1.5 * reach
      })
    {
      gesture = .resize(handle, original: held)
      return .done
    }
    let selects = tool == .select || modifiers.contains(.command)
    if selects {
      guard let hit = hit(at: point, reach: reach) else {
        if !modifiers.contains(.shift) { selection = [] }
        return .pan
      }
      if modifiers.contains(.shift) {
        selection.formSymmetricDifference([hit.id])
      } else if !selection.contains(hit.id) {
        selection = [hit.id]
      }
      startMove(at: point)
      return .done
    }
    if selectedMarks.contains(where: { $0.isTouched(at: point, reach: reach, scale: scale) }) {
      startMove(at: point)
      return .done
    }
    selection = []
    if tool == .text {
      // The end of the editing is the step to undo, not the click.
      before = nil
      if let hit = hit(at: point, reach: reach), hit.tool == .text {
        selection = [hit.id]
        return .editText(hit.id)
      }
      return .editText(addText(at: point))
    }
    add(newMark(at: point))
    gesture = .draw(anchor: point)
    return .done
  }

  package mutating func drag(to point: CGPoint, modifiers: Modifiers = []) {
    guard let gesture else { return }
    let isEven = modifiers.contains(.shift)
    switch gesture {
    case .draw(let anchor):
      travelled = travelled || anchor.distance(to: point) >= Self.clickInPoints * scale
      guard let id = selection.first else { return }
      let point = clamped(point)
      replace(id) { $0.stretch(from: anchor, to: point, isEven: isEven) }
    case .move(let start, let original):
      var step = CGVector(dx: (point.x - start.x).rounded(), dy: (point.y - start.y).rounded())
      if isEven { if abs(step.dx) > abs(step.dy) { step.dy = 0 } else { step.dx = 0 } }
      travelled = travelled || abs(step.dx) + abs(step.dy) > 0
      for (id, mark) in original { replace(id) { $0 = mark.moved(by: step) } }
    case .resize(let handle, let original):
      travelled = true
      let scale = scale
      replace(original.id) {
        $0 = original.resized(by: handle, to: point, isEven: isEven, scale: scale)
      }
    case .crop, .newCrop:
      travelled = true
      dragCrop(gesture, to: point, isEven: isEven)
    }
  }

  package mutating func release(at point: CGPoint, modifiers: Modifiers = [], reach: CGFloat) {
    if gesture != nil { drag(to: point, modifiers: modifiers) }
    if case .draw = gesture, !travelled, let id = selection.first, mark(id)?.tool != .step {
      // A click with a tool that draws means what is there already.
      drawing.marks.removeAll { $0.id == id }
      selection = hit(at: point, reach: reach).map { [$0.id] } ?? []
    }
    let wasCrop = tool == .crop
    gesture = nil
    if !wasCrop, let before, before != drawing { remember(before) }
    before = nil
  }

  /// Ends what is in progress, the crop, or the selection. Nothing of these means that the window may close.
  package mutating func cancel() -> Bool {
    nudged = nil
    if gesture != nil, let before {
      drawing = before
      selection.formIntersection(drawing.marks.map(\.id))
      if tool == .crop { pendingCrop = extent }
      gesture = nil
      self.before = nil
      return true
    }
    if tool == .crop {
      pendingCrop = nil
      tool = previousTool
      return true
    }
    guard !selection.isEmpty else { return false }
    selection = []
    return true
  }

  private mutating func startMove(at point: CGPoint) {
    gesture = .move(
      start: point, original: Dictionary(uniqueKeysWithValues: selectedMarks.map { ($0.id, $0) }))
  }

  private func hit(at point: CGPoint, reach: CGFloat) -> Mark? {
    let order = drawing.marks.enumerated().sorted { first, second in
      let isBelow = (first.element.isBelow, second.element.isBelow)
      return isBelow.0 == isBelow.1 ? first.offset > second.offset : !isBelow.0
    }
    return order.first { $0.element.isHit(at: point, tolerance: reach, scale: scale) }?.element
  }

  private func clamped(_ point: CGPoint) -> CGPoint {
    let extent = extent
    return CGPoint(
      x: min(max(point.x, extent.minX), extent.maxX), y: min(max(point.y, extent.minY), extent.maxY)
    )
  }

  // MARK: Marks

  private mutating func newMark(at point: CGPoint) -> Mark {
    let point = clamped(point)
    let style = styles[tool] ?? tool.style
    let area = CGRect(origin: point, size: .zero)
    let shape: Mark.Shape =
      switch tool {
      case .arrow: .arrow(from: point, to: point)
      case .rectangle: .rectangle(area)
      case .ellipse: .ellipse(area)
      case .pen: .pen([point])
      case .highlighter: .highlighter([point])
      case .step: .step(center: point, radius: style.thickness.step * scale)
      case .blur: .blur(area, seed: seeds.next())
      case .pixelate: .pixelate(area, seed: seeds.next())
      case .cover: .cover(area)
      case .spotlight: .spotlight(area)
      case .line, .select, .text, .crop: .line(from: point, to: point)
      }
    return Mark(shape: shape, style: style)
  }

  private mutating func add(_ mark: Mark) {
    drawing.marks.append(mark)
    selection = [mark.id]
  }

  private mutating func replace(_ id: UUID, _ change: (inout Mark) -> Void) {
    guard let index = drawing.marks.firstIndex(where: { $0.id == id }) else { return }
    change(&drawing.marks[index])
  }

  /// Puts a mark of the current tool in the middle of `area`, for a person without a mouse.
  package mutating func insert(in area: CGRect) -> Answer {
    guard tool != .select, tool != .crop else { return .done }
    let area = area.intersection(extent)
    let middle = CGPoint(x: area.midX.rounded(), y: area.midY.rounded())
    before = drawing
    defer { before = nil }
    if tool == .text { return .editText(addText(at: middle)) }
    let half = CGVector(dx: (area.width / 6).rounded(), dy: (area.height / 8).rounded())
    let start = CGPoint(x: middle.x - half.dx, y: middle.y + half.dy)
    let end = CGPoint(x: middle.x + half.dx, y: middle.y - half.dy)
    var mark = newMark(at: tool == .step ? middle : start)
    if tool != .step { mark.stretch(from: start, to: end, isEven: false) }
    let old = drawing
    add(mark)
    remember(old)
    return .done
  }

  package mutating func selectNext(backwards: Bool = false) {
    nudged = nil
    let ids = drawing.marks.map(\.id)
    guard !ids.isEmpty else { return }
    let current = ids.firstIndex { selection.contains($0) }
    let next =
      current.map { ($0 + (backwards ? ids.count - 1 : 1)) % ids.count }
      ?? (backwards ? ids.count - 1 : 0)
    selection = [ids[next]]
  }

  package mutating func select(_ ids: Set<UUID>) {
    nudged = nil
    selection = ids.intersection(drawing.marks.map(\.id))
  }

  package mutating func selectAll() { select(Set(drawing.marks.map(\.id))) }

  package mutating func deleteSelection() {
    guard !selection.isEmpty else { return }
    let gone = selection
    commit { drawing in drawing.marks.removeAll { gone.contains($0.id) } }
    selection = []
  }

  package mutating func duplicateSelection() {
    guard !selection.isEmpty else { return }
    let step = CGVector(dx: Self.copyInPoints * scale, dy: Self.copyInPoints * scale)
    let copies = selectedMarks.map { Mark(shape: $0.moved(by: step).shape, style: $0.style) }
    commit { $0.marks += copies }
    selection = Set(copies.map(\.id))
  }

  /// Moves the selection by keys. Presses in a row are one step to undo.
  package mutating func nudge(by step: CGVector) {
    guard !selection.isEmpty else { return }
    let old = drawing
    for id in selection { replace(id) { $0 = $0.moved(by: step) } }
    if nudged != selection { remember(old) } else { future = [] }
    nudged = selection
  }

  /// Makes the held mark larger or smaller by keys.
  package mutating func stretch(by step: CGVector) {
    guard let held, let handle = held.handles.last(where: { $0 == .end || $0 == .bottomRight })
    else { return }
    let old = drawing
    let corner = held.position(of: handle, scale: scale).moved(by: step)
    let scale = scale
    replace(held.id) { $0 = held.resized(by: handle, to: corner, isEven: false, scale: scale) }
    if nudged != selection { remember(old) } else { future = [] }
    nudged = selection
  }

  // MARK: Text

  private mutating func addText(at point: CGPoint) -> UUID {
    let style = styles[.text] ?? Tool.text.style
    let size = style.thickness.text * scale
    let height = TextLayout(string: "", size: size).lineHeight
    let point = clamped(point)
    let mark = Mark(
      shape: .text(
        origin: CGPoint(x: point.x, y: (point.y - height / 2).rounded()), string: "", size: size),
      style: style)
    textBefore = drawing
    add(mark)
    return mark.id
  }

  /// Ends the editing of a text. An empty one goes away.
  package mutating func setText(_ string: String, of id: UUID) {
    let old = textBefore ?? drawing
    textBefore = nil
    if string.allSatisfy(\.isWhitespace) {
      drawing.marks.removeAll { $0.id == id }
      selection.remove(id)
    } else {
      replace(id) { mark in
        if case .text(let origin, _, let size) = mark.shape {
          mark.shape = .text(origin: origin, string: string, size: size)
        }
      }
    }
    if old != drawing { remember(old) }
    before = nil
  }

  // MARK: Crop

  private mutating func pressCrop(at point: CGPoint, reach: CGFloat) {
    let crop = pendingCrop ?? extent
    let handle = Handle.around.first { $0.position(on: crop).distance(to: point) <= 2 * reach }
    let whole = CGRect(origin: .zero, size: size)
    if handle == nil, crop == whole || !crop.contains(point) {
      gesture = .newCrop(anchor: clampedToPicture(point))
    } else {
      gesture = .crop(handle, start: point, original: crop)
    }
  }

  private mutating func dragCrop(_ gesture: Gesture, to point: CGPoint, isEven: Bool) {
    let whole = CGRect(origin: .zero, size: size)
    switch gesture {
    case .newCrop(let anchor):
      let point = clampedToPicture(point)
      let area = CGRect(from: anchor, to: isEven ? point.evenly(from: anchor) : point).intersection(
        whole)
      if area.width >= Self.smallestCrop, area.height >= Self.smallestCrop {
        pendingCrop = area.integral
      }
    case .crop(nil, let start, let original):
      let step = CGVector(
        dx: min(max(point.x - start.x, -original.minX), size.width - original.maxX).rounded(),
        dy: min(max(point.y - start.y, -original.minY), size.height - original.maxY).rounded())
      pendingCrop = original.offsetBy(dx: step.dx, dy: step.dy)
    case .crop(let handle?, _, let original):
      let area = handle.resize(original, to: clampedToPicture(point), isEven: isEven).integral
        .intersection(whole)
      if area.width >= Self.smallestCrop, area.height >= Self.smallestCrop { pendingCrop = area }
    default: break
    }
  }

  private func clampedToPicture(_ point: CGPoint) -> CGPoint {
    CGPoint(x: min(max(point.x, 0), size.width), y: min(max(point.y, 0), size.height))
  }

  /// Moves or, with `isResizing`, changes the crop by keys.
  package mutating func nudgeCrop(by step: CGVector, isResizing: Bool) {
    guard let crop = pendingCrop else { return }
    let start =
      isResizing ? Handle.bottomRight.position(on: crop) : CGPoint(x: crop.midX, y: crop.midY)
    dragCrop(
      .crop(isResizing ? .bottomRight : nil, start: start, original: crop),
      to: start.moved(by: step), isEven: false)
  }

  /// Keeps the chosen part and goes back to the tool before.
  package mutating func confirmCrop() {
    guard tool == .crop else { return }
    take(previousTool)
  }

  private mutating func applyCrop() {
    let whole = CGRect(origin: .zero, size: size)
    let crop = pendingCrop == whole ? nil : pendingCrop
    pendingCrop = nil
    guard crop != drawing.crop else { return }
    commit { $0.crop = crop }
  }

  // MARK: Undo

  private mutating func commit(_ change: (inout Drawing) -> Void) {
    let old = drawing
    change(&drawing)
    if old != drawing { remember(old) }
  }

  private mutating func remember(_ old: Drawing) {
    past.append(old)
    future = []
    nudged = nil
  }

  package mutating func undo() {
    guard gesture == nil, let last = past.popLast() else { return }
    future.append(drawing)
    restore(last)
  }

  package mutating func redo() {
    guard gesture == nil, let next = future.popLast() else { return }
    past.append(drawing)
    restore(next)
  }

  private mutating func restore(_ state: Drawing) {
    nudged = nil
    drawing = state
    selection.formIntersection(state.marks.map(\.id))
    if tool == .crop { pendingCrop = extent }
  }
}

extension Mark {
  /// Lies under every other kind of mark.
  fileprivate var isBelow: Bool { hidden != nil || tool == .spotlight }

  /// Whether a held mark is meant: everything within its frame, except far from a line.
  fileprivate func isTouched(at point: CGPoint, reach: CGFloat, scale: CGFloat) -> Bool {
    switch shape {
    case .arrow, .line, .pen, .highlighter: isHit(at: point, tolerance: reach, scale: scale)
    default: frame(scale: scale).insetBy(dx: -reach, dy: -reach).contains(point)
    }
  }

  fileprivate mutating func stretch(from anchor: CGPoint, to point: CGPoint, isEven: Bool) {
    let straight = isEven ? point.straight(from: anchor) : point
    let area = CGRect(from: anchor, to: isEven ? point.evenly(from: anchor) : point)
    switch shape {
    case .arrow: shape = .arrow(from: anchor, to: straight)
    case .line: shape = .line(from: anchor, to: straight)
    case .rectangle: shape = .rectangle(area)
    case .ellipse: shape = .ellipse(area)
    case .cover: shape = .cover(area)
    case .spotlight: shape = .spotlight(area)
    case .blur(_, let seed): shape = .blur(area, seed: seed)
    case .pixelate(_, let seed): shape = .pixelate(area, seed: seed)
    case .pen(let points): shape = .pen(isEven ? [anchor, straight] : points.extended(to: point))
    case .highlighter(let points):
      shape = .highlighter(isEven ? [anchor, straight] : points.extended(to: point))
    case .step(_, let radius): shape = .step(center: point, radius: radius)
    case .text: break
    }
  }

  fileprivate mutating func fitThickness(scale: CGFloat) {
    switch shape {
    case .text(let origin, let string, _):
      shape = .text(origin: origin, string: string, size: style.thickness.text * scale)
    case .step(let center, _): shape = .step(center: center, radius: style.thickness.step * scale)
    default: break
    }
  }
}

extension [CGPoint] {
  private static let shortestStep: CGFloat = 1.5

  fileprivate func extended(to point: CGPoint) -> [CGPoint] {
    guard let last, last.distance(to: point) >= Self.shortestStep else { return self }
    return self + [point]
  }
}
