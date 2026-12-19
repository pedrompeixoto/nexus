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

    /// Where the list is, by the row at the top of the view, so a new view of
    /// it can come back there. Rows can come or go meanwhile, so an offset
    /// alone could show others.
    struct Mark: Equatable {
        var section: PullRequestSection
        var row: PullRequest.ID
        /// From the top of the view to the top of the row.
        var distance: CGFloat
        /// For when the row has gone.
        var offset: CGFloat
    }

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
    /// Where to go back to once its section is laid out.
    private var returning: Mark?

    /// For a list seen before, `mark` is where it was.
    init(returningTo mark: Mark? = nil) {
        returning = mark
    }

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
        // Not `visible`, since a move of the selection may be about to scroll.
        let viewTop = offset
        let viewHeight = visible.upperBound - visible.lowerBound
        guard viewTop > 0, rowHeight > 0 else { return nil }
        for section in PullRequestSection.allCases {
            guard let top = tops[section], let oldSection = old[section], let newSection = new[section] else { continue }
            let first = max(0, Int(((viewTop - top) / rowHeight).rounded(.up)))
            for (index, row) in oldSection.rows.enumerated().dropFirst(first) {
                let distance = top + CGFloat(index) * rowHeight - viewTop
                guard distance <= viewHeight else { break }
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

    /// Forgets the row to keep in place. Returns where to scroll to, like `rowsMoved`.
    func goToTop() -> CGFloat? {
        anchor = nil
        returning = nil
        guard offset != 0 else { return nil }
        offset = 0
        return 0
    }

    /// Call with where a section's rows are. Returns where to scroll to, to
    /// keep the anchor in place, or to go back to where the list was.
    func rowsMoved(of section: PullRequestSection, rows: [PullRequest], to frame: CGRect) -> CGFloat? {
        tops[section] = frame.minY
        if !rows.isEmpty { rowHeight = frame.height / CGFloat(rows.count) }
        if let mark = returning, mark.section == section {
            returning = nil
            guard rowHeight > 0, let index = rows.firstIndex(where: { $0.id == mark.row }) else { return mark.offset }
            anchor = (section, index, mark.distance)
        }
        return newOffset()
    }

    enum Showing: Equatable {
        case inView
        case scroll(to: CGFloat)
        /// The list hasn't been laid out yet.
        case unknown
    }

    /// How to bring all of a row into view with the shortest scroll. SwiftUI's
    /// own `scrollTo` doesn't always scroll to a row that a lazy stack hasn't
    /// laid out. Below a section's last loaded row, its page row shows too.
    func show(_ row: PullRequest.ID, in sections: Sections) -> Showing {
        let viewHeight = visible.upperBound - visible.lowerBound
        guard rowHeight > 0, viewHeight > 0 else { return .unknown }
        for section in PullRequestSection.allCases {
            guard let rows = sections[section]?.rows, let index = rows.firstIndex(where: { $0.id == row }) else { continue }
            guard let sectionTop = tops[section] else { return .unknown }
            let top = sectionTop + CGFloat(index) * rowHeight
            var bottom = top + rowHeight
            if index == rows.count - 1, sections[section]?.pageRow != nil, let pageRow = pageRows[section] {
                bottom = max(bottom, pageRow.maxY)
            }
            // The row itself comes first if both don't fit.
            let new = min(max(offset, bottom - viewHeight), top)
            guard new != offset else { return .inView }
            offset = new
            // If rows above it change before the list has scrolled, it's the
            // one to keep in place.
            anchor = (section, index, top - new)
            return .scroll(to: new)
        }
        return .unknown
    }

    /// Where the list is: the first row whose bottom is in view, else the
    /// last row above the view. Nil at the top of the list.
    func mark(in sections: Sections) -> Mark? {
        if let returning { return returning }
        guard visible.lowerBound > 0, rowHeight > 0 else { return nil }
        var above: Mark?
        for section in PullRequestSection.allCases {
            guard let top = tops[section], let rows = sections[section]?.rows, !rows.isEmpty else { continue }
            let index = min(max(0, Int(((visible.lowerBound - top) / rowHeight).rounded(.down))), rows.count - 1)
            let distance = top + CGFloat(index) * rowHeight - visible.lowerBound
            let mark = Mark(section: section, row: rows[index].id, distance: distance, offset: visible.lowerBound)
            if distance + rowHeight > 0 { return mark }
            above = mark
        }
        return above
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
