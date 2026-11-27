import Foundation

// Every additional domain block has a visible owner in the service manager.
// Adult feed rules remain a separate, higher-priority policy.
enum ServiceCategory: String, CaseIterable, Identifiable, Sendable {
    case social = "Social & media"
    case search = "Search engines"
    case tools = "Web tools"
    case always = "Always blocked"
    var id: String { rawValue }
}

struct ServiceDefinition: Identifiable, Sendable {
    let id: String
    let name: String
    let category: ServiceCategory
    let domains: [String]
    var canUnlock: Bool { category != .always }
    init(_ id: String, _ name: String, _ category: ServiceCategory, _ domains: [String]) {
        self.id = id; self.name = name; self.category = category; self.domains = domains
    }
}

enum ServiceCatalog {
    static let all: [ServiceDefinition] = [
        .init("youtube", "YouTube", .social, ["youtube.com", "youtu.be", "youtube-nocookie.com", "googlevideo.com", "ytimg.com"]),
        .init("instagram", "Instagram", .social, ["instagram.com", "cdninstagram.com"]),
        .init("tiktok", "TikTok", .social, ["tiktok.com", "tiktokcdn.com", "tiktokv.com", "byteoversea.com"]),
        .init("facebook", "Facebook", .social, ["facebook.com", "fb.com", "fb.watch", "fbcdn.net"]),
        .init("x", "X / Twitter", .social, ["x.com", "twitter.com", "t.co", "twimg.com", "nitter.net", "nitter.poast.org"]),
        .init("reddit", "Reddit", .social, ["reddit.com", "redd.it", "redditmedia.com", "redditstatic.com", "libreddit.spike.codes", "redlib.catsarch.com"]),
        .init("threads", "Threads", .social, ["threads.net", "threads.com"]),
        .init("pinterest", "Pinterest", .social, ["pinterest.com", "pinterest.co.uk", "pinterest.ca", "pinterest.com.au", "pinterest.de", "pinterest.fr", "pinterest.es", "pinterest.it", "pinterest.jp", "pinterest.com.mx", "pinterest.com.br", "pin.it", "pinimg.com"]),
        .init("tumblr", "Tumblr", .social, ["tumblr.com", "tumblr.co"]),
        .init("imgur", "Imgur", .social, ["imgur.com"]),
        .init("twitch", "Twitch", .social, ["twitch.tv", "ttvnw.net", "jtvnw.net"]),
        .init("vimeo", "Vimeo", .social, ["vimeo.com", "vimeocdn.com"]),
        .init("dailymotion", "Dailymotion", .social, ["dailymotion.com", "dmcdn.net"]),
        .init("flickr", "Flickr", .social, ["flickr.com", "staticflickr.com"]),
        .init("deviantart", "DeviantArt", .social, ["deviantart.com", "wixmp.com"]),
        .init("pixiv", "Pixiv", .social, ["pixiv.net", "pximg.net"]),
        .init("9gag", "9GAG", .social, ["9gag.com", "9cache.com"]),
        .init("4chan", "4chan", .social, ["4chan.org", "4channel.org", "4cdn.org"]),
        .init("8kun", "8kun", .social, ["8kun.top"]),
        .init("bing", "Bing", .search, ["bing.com", "bing.net"]),
        .init("duckduckgo", "DuckDuckGo", .search, ["duckduckgo.com", "duck.com"]),
        .init("yahoo", "Yahoo Search", .search, ["search.yahoo.com", "yimg.com"]),
        .init("aol", "AOL Search", .search, ["search.aol.com"]),
        .init("yandex", "Yandex", .search, ["yandex.com", "yandex.ru", "yandex.by", "yandex.kz", "yandex.com.tr", "yandex.net", "ya.ru"]),
        .init("startpage", "Startpage", .search, ["startpage.com", "startpage.net"]),
        .init("qwant", "Qwant", .search, ["qwant.com"]),
        .init("ecosia", "Ecosia", .search, ["ecosia.org"]),
        .init("mojeek", "Mojeek", .search, ["mojeek.com"]),
        .init("swisscows", "Swisscows", .search, ["swisscows.com"]),
        .init("dogpile", "Dogpile", .search, ["dogpile.com"]),
        .init("metager", "MetaGer", .search, ["metager.org", "metager.de"]),
        .init("ask", "Ask", .search, ["ask.com"]),
        .init("search-com", "Search.com", .search, ["search.com"]),
        .init("baidu", "Baidu", .search, ["baidu.com"]),
        .init("sogou", "Sogou", .search, ["sogou.com", "soso.com"]),
        .init("so", "360 Search", .search, ["so.com"]),
        .init("naver", "Naver", .search, ["naver.com", "search.naver.com"]),
        .init("kagi", "Kagi", .search, ["kagi.com"]),
        .init("searx", "SearX / SearXNG instances", .search, ["searx.space", "searx.be", "searx.me", "searx.org", "searxng.org", "search.disroot.org", "search.inetol.net"]),
        .init("4get", "4get", .search, ["4get.ca", "4get.ch"]),
        .init("stract", "Stract", .search, ["stract.com"]),
        .init("mwmbl", "Mwmbl", .search, ["mwmbl.org"]),
        .init("presearch", "Presearch", .search, ["presearch.com", "presearch.org"]),
        .init("ubuntu-search", "Ubuntu Search", .search, ["search.ubuntu.com"]),
        .init("google-lens", "Google Lens", .tools, ["lens.google.com", "lens.google"]),
        .init("google-translate", "Google Translate", .tools, ["translate.google.com", "translate.goog"]),
        .init("google-cache", "Google Web Light / Cache", .tools, ["googleweblight.com", "webcache.googleusercontent.com"]),
        .init("adult-services", "Known adult platforms", .always, ["rule34.xxx", "rule34.paheal.net", "redgifs.com", "gfycat.com", "onlyfans.com", "fansly.com", "fapello.com"]),
        .init("proxysite", "ProxySite", .always, ["proxysite.com"]),
        .init("croxyproxy", "CroxyProxy", .always, ["croxyproxy.com", "croxyproxy.rocks"]),
        .init("hideme", "hide.me", .always, ["hide.me"]),
        .init("hidester", "Hidester", .always, ["hidester.com"]),
        .init("kproxy", "KProxy", .always, ["kproxy.com"]),
        .init("whoer", "Whoer", .always, ["whoer.net"]),
        .init("hidden-host", "Encrypted destination cover host", .always, ["cloudflare-ech.com"]),
    ]
    static let optional = all.filter(\.canUnlock)
    static let optionalIDs = Set(optional.map(\.id))
    static let permanentDomains = all.filter { !$0.canUnlock }.flatMap(\.domains)
}
