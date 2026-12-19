import Foundation

nonisolated enum ReviewAlerts {
    static let host = "pull-requests"

    static func ready(_ review: Review) -> Alert {
        let target = review.target
        return Alert(
            id: "review-\(review.runID.uuidString.lowercased())",
            title: "Review ready",
            subtitle: "\(target.repository) #\(target.number)",
            body: "Select it in Pull requests and press t to read the findings.",
            spokenText: "The review of \(target.repository.split(separator: "/").last ?? "") number \(target.number) is ready",
            url: url(for: review.id),
            group: "reviews"
        )
    }

    /// Opens Nexus with the pull request selected.
    static func url(for pullRequest: PullRequest.ID) -> URL {
        var components = URLComponents()
        components.scheme = AgentsModel.alertScheme
        components.host = host
        components.queryItems = [URLQueryItem(name: "id", value: pullRequest)]
        return components.url!
    }

    static func pullRequest(fromAlertURL url: URL) -> PullRequest.ID? {
        guard url.scheme == AgentsModel.alertScheme, url.host() == host else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
    }
}
