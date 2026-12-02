import Foundation

struct ReadabilityOptions {
    static let defaultMaxElemsToParse = 0
    static let defaultNTopCandidates = 5
    static let defaultCharThreshold = 500

    typealias Serializer = (Element) -> String

    var debug: Bool
    var maxElemsToParse: Int
    var nbTopCandidates: Int
    var charThreshold: Int
    var classesToPreserve: [String]
    var keepClasses: Bool
    var serializer: Serializer?
    var useXMLSerializer: Bool
    var disableJSONLD: Bool
    var allowedVideoRegex: NSRegularExpression?
    var linkDensityModifier: Double

    init(debug: Bool = false,
                maxElemsToParse: Int = ReadabilityOptions.defaultMaxElemsToParse,
                nbTopCandidates: Int = ReadabilityOptions.defaultNTopCandidates,
                charThreshold: Int = ReadabilityOptions.defaultCharThreshold,
                classesToPreserve: [String] = [],
                keepClasses: Bool = false,
                serializer: Serializer? = nil,
                useXMLSerializer: Bool = false,
                disableJSONLD: Bool = false,
                allowedVideoRegex: NSRegularExpression? = nil,
                linkDensityModifier: Double = 0.0) {
        self.debug = debug
        self.maxElemsToParse = maxElemsToParse
        self.nbTopCandidates = nbTopCandidates
        self.charThreshold = charThreshold
        self.classesToPreserve = classesToPreserve
        self.keepClasses = keepClasses
        self.serializer = serializer
        self.useXMLSerializer = useXMLSerializer
        self.disableJSONLD = disableJSONLD
        self.allowedVideoRegex = allowedVideoRegex
        self.linkDensityModifier = linkDensityModifier
    }
}

struct ArticleGrabberOptions {
    var stripUnlikelyCandidates: Bool = true
    var weightClasses: Bool = true
    var cleanConditionally: Bool = true
}

final class ArticleMetadata {
    var creatorNames: [String] = []
    var title: String?
    var byline: String?
    var excerpt: String?
    var dir: String?
    var charset: String?
    var siteName: String?
    var publishedTime: String?
}

final class ReadabilityObject {
    var contentScore: Double = 0.0
}

final class Article {
    let uri: String
    var title: String?
    var articleContent: Element? {
        didSet { cachedTextContent = nil }
    }
    var excerpt: String?
    var byline: String?
    var dir: String?
    var charset: String?
    private var cachedTextContent: String?

    init(uri: String) {
        self.uri = uri
    }

    var content: String? { try? articleContent?.html() }
    var contentWithUtf8Encoding: String? { getContent(withEncoding: "utf-8") }
    var contentWithDocumentsCharsetOrUtf8: String? { getContent(withEncoding: charset ?? "utf-8") }
    var textContent: String? {
        if let cachedTextContent { return cachedTextContent }
        let value = (try? articleContent?.text()) ?? articleContent?.ownText()
        cachedTextContent = value
        return value
    }
    var length: Int { textContent?.count ?? -1 }

    private func getContent(withEncoding encoding: String) -> String? {
        guard let content else { return nil }
        return """
        <html>
          <head>
            <meta charset=\"\(encoding)\"/>
          </head>
          <body>
            \(content)
          </body>
        </html>
        """
    }
}
