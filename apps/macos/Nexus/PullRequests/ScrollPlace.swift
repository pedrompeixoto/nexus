import SwiftUI

/// Keeps the rows on screen where they are when a refresh or a new page adds
/// or removes rows above them, or a page row above them changes height or
/// goes. SwiftUI keeps the scroll offset instead, so the rows would move under
/// the reader.
///
/// All rows have the same height, so where a section's rows start says where
/// each of them is, also when the list hasn't laid it out.
final class ScrollPlace {
    /// What decides a section's height.
    struct Section: Equatable {
        enum PageRow: Equatable {
            case loading
            case failed(GitHubError)
        }

        var rows: [PullRequest]
        var pageRow: PageRow?
    }

    typealias Sections = [PullRequestSection: Section]

    /// The part of the content on screen.
    var visible: ClosedRange<CGFloat> = 0 ... 0 {
        didSet {
            anchor = nil
            offset = visible.lowerBound
        }
    }

    private var tops: [PullRequestSection: CGFloat] = [:]
    private var pageRows: [PullRequestSection: CGRect] = [:]
    private var rowHeight: CGFloat = 0
    /// The row to keep at `distance` from the top of the view.
    private var anchor: (section: PullRequestSection, index: Int, distance: CGFloat)?
    /// Where the list is, or is about to scroll to.
    private var offset: CGFloat = 0

    func shows(_ frame: CGRect) -> Bool {
        visible.contains(frame.minY) && visible.contains(frame.maxY)
    }

    /// Call before the new sections are laid out. The anchor is the first row
    /// on screen without an update, since an updated one moves to the top. At
    /// the top of the list there's none, so new pull requests come into view.
    /// A page row that changes in full view has none below it either, so it
    /// changes in place.
    ///
    /// Returns where to scroll to, like `rowsMoved`.
    func sectionsWillChange(from old: Sections, to new: Sections) -> CGFloat? {
        anchor = nil
        guard visible.lowerBound > 0, rowHeight > 0 else { return nil }
        for section in PullRequestSection.allCases {
            guard let top = tops[section], let oldSection = old[section], let newSection = new[section] else { continue }
            let first = max(0, Int(((visible.lowerBound - top) / rowHeight).rounded(.up)))
            for (index, row) in oldSection.rows.enumerated().dropFirst(first) {
                let distance = top + CGFloat(index) * rowHeight - visible.lowerBound
                guard distance <= visible.upperBound - visible.lowerBound else { break }
                guard let newIndex = newSection.rows.firstIndex(of: row) else { continue }
                anchor = (section, newIndex, distance)
                return newOffset()
            }
            if oldSection.pageRow != nil, oldSection.rows == newSection.rows, oldSection.pageRow != newSection.pageRow,
               let pageRow = pageRows[section], shows(pageRow) {
                return nil
            }
        }
        return nil
    }

    /// Call with where a section's rows are. Returns where to scroll to, to
    /// keep the anchor in place.
    func rowsMoved(of section: PullRequestSection, count: Int, to frame: CGRect) -> CGFloat? {
        tops[section] = frame.minY
        if count > 0 { rowHeight = frame.height / CGFloat(count) }
        return newOffset()
    }

    /// Call with where a section's page row is.
    func pageRowMoved(of section: PullRequestSection, to frame: CGRect) {
        pageRows[section] = frame
    }

    /// Nil when the list is already there, since each scroll makes SwiftUI
    /// build all the rows on screen again.
    private func newOffset() -> CGFloat? {
        guard let anchor, let top = tops[anchor.section] else { return nil }
        let new = max(0, top + CGFloat(anchor.index) * rowHeight - anchor.distance)
        guard new != offset else { return nil }
        offset = new
        return new
    }
}
