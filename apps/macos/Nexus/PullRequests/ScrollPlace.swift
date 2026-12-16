import SwiftUI

/// Keeps the rows on screen where they are when a refresh or a new page adds
/// or removes rows above them. SwiftUI keeps the scroll offset instead, so the
/// rows would move under the reader.
final class ScrollPlace {
    /// The part of the content on screen.
    var visible: ClosedRange<CGFloat> = 0 ... 0 {
        didSet { anchor = nil }
    }

    private var tops: [PullRequest.ID: CGFloat] = [:]
    private var anchor: (id: PullRequest.ID, distance: CGFloat)?

    /// Call before the new rows are laid out. The anchor is the first row on
    /// screen without an update, since an updated one moves to the top. At the
    /// top of the list there's none, so new pull requests come into view.
    func rowsWillChange(from old: [PullRequest], to new: [PullRequest]) {
        anchor = nil
        guard visible.lowerBound > 0 else { return }
        let updates = Dictionary(new.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: { first, _ in first })
        for pr in old where updates[pr.id] == pr.updatedAt {
            guard let top = tops[pr.id], visible.contains(top) else { continue }
            anchor = (pr.id, top - visible.lowerBound)
            return
        }
    }

    /// Returns where to scroll to when the anchor moved.
    func rowMoved(_ id: PullRequest.ID, to top: CGFloat) -> CGFloat? {
        tops[id] = top
        guard let anchor, anchor.id == id else { return nil }
        self.anchor = nil
        return top - anchor.distance
    }
}
