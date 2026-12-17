import Foundation

@main
struct NavigationChecks {
    static func main() {
        let links: [(String, AppDestination)] = [
            ("https://kareysharey.com", .records),
            ("https://archive.kareysharey.com/", .factory),
            ("https://weight.kareysharey.com", .feeding),
            ("https://tox.kareysharey.com/", .toxin)
        ]
        for (url, destination) in links {
            precondition(AppDestination(shortcut: URL(string: url)!) == destination)
        }
        for url in ["tel:12345", "https://kareysharey.com/settings",
                    "https://wrong.example", "https://tox.kareysharey.com/?key=1",
                    "https://archive.kareysharey.com.example/", "mailto:user@example.com"] {
            precondition(AppDestination(shortcut: URL(string: url)!) == nil)
        }
        precondition(ReleaseInfo.description.contains("Build"))
        print("All four shortcuts route locally. Unrelated links retain their own handlers.")
    }
}
