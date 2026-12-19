import Foundation

nonisolated enum ReviewAlerts {
    static let host = "pull-requests"

    static func ready(_ review: Review) -> Alert {
        let target = review.target
        return Alert(
            id: "review-\(review.runID.uuidString.lowercased())",
            title: "Review ready",
            subtitle: "\(target.repository) #\(target.number)",
            body: "Read the findings and post your replies.",
            spokenText: "The review of \(target.repository.split(separator: "/").last ?? "") number \(target.number) is ready",
            url: url(for: review.id),
            group: "reviews"
        )
    }

    /// The API failed, or Claude ended its turn before the review was done.
    static func stopped(_ review: Review, why: String) -> Alert {
        let target = review.target
        return Alert(
            id: "review-\(review.runID.uuidString.lowercased())",
            title: "Review needs you",
            subtitle: "\(target.repository) #\(target.number)",
            body: why,
            spokenText: "The review of \(target.repository.split(separator: "/").last ?? "") number \(target.number) needs you",
            url: url(for: review.id),
            group: "reviews"
        )
    }

    /// Opens Nexus with the review's draft replies.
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
