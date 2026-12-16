import SwiftUI

/// Keeps the rows on screen where they are when a refresh or a new page adds
/// or removes rows above them. SwiftUI keeps the scroll offset instead, so the
/// rows would move under the reader.
final class ScrollPlace {
    /// A row to keep in place, at `distance` from the top of the view.
    private struct Anchor {
        let id: PullRequest.ID
        let distance: CGFloat
        /// Where to scroll to if the anchor only moves by whole rows. Until
        /// the list is there, it only guesses where the anchor is.
        let estimate: CGFloat?
        var hasArrived: Bool
    }

    private var visible: ClosedRange<CGFloat> = 0 ... 0
    private var frames: [PullRequest.ID: ClosedRange<CGFloat>] = [:]
    /// The rows the list lays out. The frame of any other is out of date.
    private var shown: Set<PullRequest.ID> = []
    private var anchor: Anchor?

    func rowAppeared(_ id: PullRequest.ID) { shown.insert(id) }
    func rowDisappeared(_ id: PullRequest.ID) { shown.remove(id) }

    /// Call with the part of the content on screen. Returns whether that's
    /// where `rowsWillChange` said to scroll to, so `correction` is worth a look
    /// once the list has laid out the rows there.
    func scrolled(to visible: ClosedRange<CGFloat>) -> Bool {
        self.visible = visible
        guard let estimate = anchor?.estimate, abs(visible.lowerBound - estimate) < 1 else {
            anchor = nil
            return false
        }
        anchor?.hasArrived = true
        return true
    }

    /// Call before the new rows are laid out. The anchor is the first row on
    /// screen without an update, since an updated one moves to the top. At the
    /// top of the list there's none, so new pull requests come into view.
    ///
    /// Returns where to scroll to when the anchor got other rows above it.
    func rowsWillChange(from old: [PullRequest], to new: [PullRequest]) -> CGFloat? {
        anchor = nil
        guard visible.lowerBound > 0 else { return nil }
        let places = Dictionary(new.enumerated().map { ($1.id, ($0, $1.updatedAt)) }, uniquingKeysWith: { first, _ in first })
        for (oldIndex, pr) in old.enumerated() {
            guard shown.contains(pr.id), let frame = frames[pr.id], visible.contains(frame.lowerBound),
                  let (newIndex, updatedAt) = places[pr.id], updatedAt == pr.updatedAt
            else { continue }
            let rowHeight = frame.upperBound - frame.lowerBound
            let estimate = newIndex == oldIndex ? nil : max(0, visible.lowerBound + CGFloat(newIndex - oldIndex) * rowHeight)
            anchor = Anchor(id: pr.id, distance: frame.lowerBound - visible.lowerBound, estimate: estimate, hasArrived: estimate == nil)
            return estimate
        }
        return nil
    }

    /// Returns where to scroll to when the anchor moved.
    func rowMoved(_ id: PullRequest.ID, to frame: ClosedRange<CGFloat>) -> CGFloat? {
        frames[id] = frame
        return anchor?.id == id ? correction() : nil
    }

    /// Returns where to scroll to when the anchor isn't in its place.
    func correction() -> CGFloat? {
        guard let anchor, anchor.hasArrived, let frame = frames[anchor.id] else { return nil }
        self.anchor = nil
        let offset = frame.lowerBound - anchor.distance
        return offset == visible.lowerBound ? nil : offset
    }
}
