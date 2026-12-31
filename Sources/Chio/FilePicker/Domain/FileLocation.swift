import Foundation

enum FileLocation {
    static let problem = "Choose an absolute local file path."

    static func normalized(_ url: URL) -> URL? {
        let host = url.host
        let hasLocalHost = host == nil || host == "" || host == "localhost"
        guard url.isFileURL, url.baseURL == nil, url.query == nil, url.fragment == nil,
              hasLocalHost else {
            return nil
        }

        // URL.path can drop an encoded NUL and leave a different path behind.
        guard let encodedPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              let path = encodedPath.removingPercentEncoding else {
            return nil
        }

        guard path.hasPrefix("/"), !path.contains("\0") else {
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
