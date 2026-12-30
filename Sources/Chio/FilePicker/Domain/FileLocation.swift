import Foundation

enum FileLocation {
    static let problem = "Choose an absolute local file path."

    static func normalized(_ url: URL) -> URL? {
        // URL.path can drop an encoded NUL and leave a different path behind.
        guard url.isFileURL, url.baseURL == nil, url.query == nil, url.fragment == nil,
              url.host == nil || url.host == "" || url.host == "localhost",
              let encodedPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              let path = encodedPath.removingPercentEncoding, path.hasPrefix("/"), !path.contains("\0") else {
            return nil
        }

        // Keep the chosen path even when it goes through a symlink.
        let components = path.split(separator: "/").reduce(into: [Substring]()) { components, component in
            switch component {
            case ".": break
            case "..": _ = components.popLast()
            default: components.append(component)
            }
        }
        return URL(fileURLWithPath: "/" + components.joined(separator: "/"), isDirectory: false)
    }
}
