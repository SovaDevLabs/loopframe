.pragma library

var sample = "https://www.tiktok.com/@scout2015/video/6718335390845095173"
var home = "https://www.tiktok.com/"
var clips = /^(?:https:\/\/)?(?:(?:www|m)\.)?tiktok\.com\/@([A-Za-z0-9._]{1,32})\/(video|photo)\/(\d{10,22})\/?(?:[?#][^\s]*)?$/i
var embed = /^https:\/\/www\.tiktok\.com\/player\/v1\/(\d{10,22})\/?(?:[?#][^\s]*)?$/i
var shortened = /^(?:https:\/\/)?((?:vm|vt)\.tiktok\.com\/[A-Za-z0-9_-]+\/?|(?:(?:www|m)\.)?tiktok\.com\/t\/[A-Za-z0-9_-]+\/?)(?:[?#][^\s]*)?$/i

function parse(input) {
    var value = String(input).trim()
    if (value.length > 3000 || /[\u0000-\u0020\u007f]/.test(value))
        return null

    var match = clips.exec(value)
    if (match) {
        var kind = match[2].toLowerCase()
        return {
            id: match[3],
            creator: "@" + match[1],
            url: home + "@" + match[1] + "/" + kind + "/" + match[3]
        }
    }

    match = embed.exec(value)
    if (match)
        return { id: match[1], creator: "", url: home + "player/v1/" + match[1] }

    match = shortened.exec(value)
    return match ? { shortUrl: "https://" + match[1] } : null
}

function fromText(input) {
    var text = String(input).trim()
    var parsed = parse(text)
    if (parsed || text.length > 4000)
        return parsed

    var urls = text.match(/https:\/\/[^\s<>"«»]+/gi) || []
    for (var i = 0; i < urls.length; ++i) {
        parsed = parse(urls[i].replace(/[)\]}.!,;]+$/, ""))
        if (parsed)
            return parsed
    }
    return null
}
